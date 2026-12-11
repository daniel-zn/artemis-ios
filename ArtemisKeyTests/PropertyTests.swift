//
//  PropertyTests.swift
//  ArtemisKeyTests
//
//  Property-based tests and bounded state-space model checking for HostKeyboard
//  (Artemis/Desktop/HostKeyboard.swift). Guards modifier balance, Alt held across
//  Alt+Tab, Win+L lock shortcut, dropped press/release recovery, and follow ownership.
//

import Foundation

/// Deterministic SplitMix64 PRNG for reproducible property tests.
struct KeyPRNG {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }

    mutating func int(in range: Range<Int>) -> Int {
        range.lowerBound + Int(next() % UInt64(range.count))
    }

    mutating func bool() -> Bool { (next() & 1) == 1 }

    mutating func pick<T>(_ items: [T]) -> T { items[int(in: 0..<items.count)] }
}

private let sampleKeys: [UInt16] = [
    0x09, // Tab
    0x4C, // L
    0x43, // C
    0x44, // D
    0x1B, // Esc
    0xA2, 0xA3, // LCtrl, RCtrl
    0xA4, 0xA5, // LAlt, RAlt
    0x5B, 0x5C, // LWin, RWin
    0xA0, 0xA1, // LShift, RShift
]

private let nonModifierKeys: [UInt16] = [0x09, 0x4C, 0x43, 0x44, 0x1B]

/// Verifies HostKeyboard invariants across arbitrary random sequences of set, stroke, follow, and releaseAll.
func testKeyPipelineProperties() {
    var rng = KeyPRNG(state: 0xA7E3_1501)
    var ok = true
    var detail = ""

    for trial in 0..<250 {
        var kb = HostKeyboard()
        let steps = rng.int(in: 5..<40)
        for step in 0..<steps {
            let op = rng.int(in: 0..<5)
            var emitted: [HostKeyEvent] = []
            switch op {
            case 0:
                let k = rng.pick(sampleKeys)
                let down = rng.bool()
                emitted = kb.set(k, down: down, quietly: rng.bool())
            case 1:
                let k = rng.pick(nonModifierKeys)
                let mods = UInt8(rng.int(in: 0..<16))
                let s = kb.stroke(k, modifiers: mods, nonNormalized: rng.bool())
                emitted = s.press + s.release
            case 2:
                let held = UInt8(rng.int(in: 0..<16))
                emitted = kb.follow(held: held)
            case 3:
                let mods = UInt8(rng.int(in: 0..<16))
                let (e, pressed) = kb.pressModifiers(mods)
                emitted = e + kb.releaseModifiers(pressed)
            default:
                emitted = kb.releaseAll()
            }

            // Invariant 1: down never has duplicate key codes
            if Set(kb.down).count != kb.down.count {
                ok = false; detail = "trial \(trial) step \(step): duplicate keys in down \(kb.down)"; break
            }
            // Invariant 2: modifiers bitmask matches OR of Modifier(keyCode:) over down
            let expectedMods = kb.down.compactMap(Modifier.init(keyCode:)).reduce(UInt8(0)) { $0 | $1.flag }
            if kb.modifiers != expectedMods {
                ok = false; detail = "trial \(trial) step \(step): modifiers \(kb.modifiers) != \(expectedMods)"; break
            }
            // Invariant 3: the final emitted event (if any) carries the resulting modifier bitmask
            if let last = emitted.last, last.modifiers != kb.modifiers {
                ok = false; detail = "trial \(trial) step \(step): last event mods \(last.modifiers) != \(kb.modifiers)"; break
            }
        }
        if !ok { break }

        // Invariant 4: releaseAll leaves zero keys and zero modifiers down, and releases every currently down key
        let before = kb.down
        let rel = kb.releaseAll()
        if !kb.down.isEmpty || kb.modifiers != 0 {
            ok = false; detail = "trial \(trial): releaseAll left down=\(kb.down)"; break
        }
        if rel.count != before.count || rel.contains(where: { $0.down }) {
            ok = false; detail = "trial \(trial): releaseAll mismatch before=\(before) rel=\(rel)"; break
        }
    }
    check("property: random key sequences keep no duplicates, exact modifiers, clean releaseAll (250 trials)", ok, detail)
}

/// Verifies Alt stays held across any number of Tab presses (hardware, locked key row, or follow) and releases cleanly.
func testAltTabProperty() {
    var rng = KeyPRNG(state: 0xA177_AB02)
    var ok = true
    var detail = ""

    for trial in 0..<150 {
        var kb = HostKeyboard()
        let source = rng.int(in: 0..<3) // 0: hardware Alt, 1: key row locked Alt, 2: follow(held: alt)
        let tabCount = rng.int(in: 1..<10)
        var events: [HostKeyEvent] = []

        switch source {
        case 0: events += kb.set(Modifier.alt.keyCode, down: true)
        case 1: events += kb.set(Modifier.alt.keyCode, down: true, quietly: true)
        default: events += kb.follow(held: Modifier.alt.flag)
        }

        for _ in 0..<tabCount {
            if rng.bool() {
                let s = kb.stroke(0x09, modifiers: rng.bool() ? Modifier.alt.flag : 0)
                events += s.press + s.release
            } else {
                events += kb.follow(held: Modifier.alt.flag)
                events += kb.set(0x09, down: true) + kb.set(0x09, down: false)
            }
            if !kb.isDown(Modifier.alt.keyCode) || (kb.modifiers & Modifier.alt.flag) == 0 {
                ok = false; detail = "trial \(trial): Alt dropped mid-Alt+Tab"; break
            }
        }
        if !ok { break }

        // No Alt-up event occurred before final release
        if events.contains(where: { $0.keyCode == Modifier.alt.keyCode && !$0.down }) {
            ok = false; detail = "trial \(trial): premature Alt up in \(events)"; break
        }
        // Every Tab down carried +alt
        let tabDowns = events.filter { $0.keyCode == 0x09 && $0.down }
        if tabDowns.count != tabCount || tabDowns.contains(where: { ($0.modifiers & Modifier.alt.flag) == 0 }) {
            ok = false; detail = "trial \(trial): Tab missing +alt"; break
        }

        // Release Alt
        if source == 2 {
            events += kb.follow(held: 0)
        } else {
            events += kb.set(Modifier.alt.keyCode, down: false, quietly: source == 1)
        }
        if !kb.down.isEmpty || kb.modifiers != 0 {
            ok = false; detail = "trial \(trial): Alt stuck down after release"; break
        }
    }
    check("property: Alt stays held across Alt+Tab and releases cleanly (150 trials)", ok, detail)
}

/// Verifies Win+L sends L down with Win modifier held and leaves no modifiers stuck down afterwards.
func testWinLLockProperty() {
    var rng = KeyPRNG(state: 0x5B4C_0003)
    var ok = true
    var detail = ""

    for trial in 0..<100 {
        var kb = HostKeyboard()
        // Optional noise before Win+L (e.g. dropped Alt from prior shortcut)
        if rng.bool() {
            _ = kb.follow(held: Modifier.alt.flag)
            _ = kb.set(0x09, down: true)
            _ = kb.set(0x09, down: false)
        }
        var events: [HostKeyEvent] = []
        switch rng.int(in: 0..<3) {
        case 0:
            // Key row latched Win + L
            events += kb.follow(held: 0)
            let s = kb.stroke(0x4C, modifiers: Modifier.win.flag, nonNormalized: rng.bool())
            events += s.press + s.release
        case 1:
            // Hardware Win held + L
            events += kb.follow(held: 0)
            events += kb.set(0x5B, down: true)
            events += kb.set(0x4C, down: true) + kb.set(0x4C, down: false)
            events += kb.set(0x5B, down: false)
        default:
            // Dropped Win press: follow(held: win) + L + follow(held: 0)
            events += kb.follow(held: Modifier.win.flag)
            events += kb.set(0x4C, down: true) + kb.set(0x4C, down: false)
            events += kb.follow(held: 0)
        }
        let lDown = events.first { $0.keyCode == 0x4C && $0.down }
        let lUp = events.first { $0.keyCode == 0x4C && !$0.down }
        if lDown == nil || lUp == nil || (lDown!.modifiers & Modifier.win.flag) == 0 {
            ok = false; detail = "trial \(trial): Win+L missing +win on L down: \(events)"; break
        }
        if !kb.down.isEmpty || kb.modifiers != 0 {
            ok = false; detail = "trial \(trial): keys left down after Win+L: \(kb.down)"; break
        }
    }
    check("property: Win+L always carries +win and leaves no stuck modifiers (100 trials)", ok, detail)
}

/// Verifies follow(held:) never releases a modifier that was pressed by set(_, down: true) after an earlier follow release.
func testFollowOwnershipProperty() {
    var rng = KeyPRNG(state: 0xF011_0404)
    var ok = true
    var detail = ""

    for trial in 0..<200 {
        var kb = HostKeyboard()
        let mod = rng.pick(Modifier.allCases)
        // 1. follow puts `mod` down
        _ = kb.follow(held: mod.flag)
        // 2. `mod` is released via its own key up or releaseAll (not via follow(held: 0))
        if rng.bool() {
            _ = kb.set(mod.keyCode, down: false)
        } else {
            _ = kb.releaseAll()
        }
        // 3. Key row or hardware key now presses `mod` down
        _ = kb.set(mod.keyCode, down: true, quietly: rng.bool())
        // 4. Subsequent hardware key arrives with held = 0
        let stray = kb.follow(held: 0)
        if !kb.isDown(mod.keyCode) || !stray.isEmpty {
            ok = false
            detail = "trial \(trial) (\(mod.rawValue)): follow(held: 0) released externally-pressed modifier: \(stray)"
            break
        }
    }
    check("property: follow(held: 0) never releases a modifier pressed by set() after prior follow release (200 trials)", ok, detail)
}

/// Bounded BFS over HostKeyboard states (2 modifiers: ctrl, alt + 1 key: tab) verifying structural invariants on every reachable state.
func testHostKeyboardExhaustiveBFS() {
    struct StateKey: Hashable {
        let down: [UInt16]
        let followReleasable: UInt8
    }

    func probeFollowReleasable(_ kb: HostKeyboard) -> UInt8 {
        var copy = kb
        let events = copy.follow(held: 0)
        return events.filter { !$0.down }.compactMap { Modifier(keyCode: $0.keyCode) }.reduce(0) { $0 | $1.flag }
    }

    var visited: Set<StateKey> = []
    var queue: [HostKeyboard] = [HostKeyboard()]
    var idx = 0
    var ok = true
    var detail = ""
    let maxStates = 4000

    let ops: [(HostKeyboard) -> HostKeyboard] = [
        { var k = $0; _ = k.set(Modifier.ctrl.keyCode, down: true); return k },
        { var k = $0; _ = k.set(Modifier.ctrl.keyCode, down: false); return k },
        { var k = $0; _ = k.set(Modifier.alt.keyCode, down: true, quietly: true); return k },
        { var k = $0; _ = k.set(Modifier.alt.keyCode, down: false, quietly: true); return k },
        { var k = $0; _ = k.set(0x09, down: true); return k },
        { var k = $0; _ = k.set(0x09, down: false); return k },
        { var k = $0; _ = k.follow(held: 0); return k },
        { var k = $0; _ = k.follow(held: Modifier.alt.flag); return k },
        { var k = $0; _ = k.follow(held: Modifier.ctrl.flag | Modifier.alt.flag); return k },
        { var k = $0; _ = k.stroke(0x09, modifiers: Modifier.alt.flag); return k },
        { var k = $0; _ = k.releaseAll(); return k },
    ]

    while idx < queue.count && visited.count < maxStates {
        let cur = queue[idx]; idx += 1
        let key = StateKey(down: cur.down, followReleasable: probeFollowReleasable(cur))
        if visited.contains(key) { continue }
        visited.insert(key)

        // Check invariants on this reachable state
        if Set(cur.down).count != cur.down.count {
            ok = false; detail = "duplicate in down: \(cur.down)"; break
        }
        let expectedMods = cur.down.compactMap(Modifier.init(keyCode:)).reduce(UInt8(0)) { $0 | $1.flag }
        if cur.modifiers != expectedMods {
            ok = false; detail = "modifiers mismatch: \(cur.modifiers) vs \(expectedMods)"; break
        }
        // Every follow-releasable modifier must currently be in `down`
        if (key.followReleasable & ~cur.modifiers) != 0 {
            ok = false; detail = "followReleasable \(key.followReleasable) not subset of modifiers \(cur.modifiers)"; break
        }

        for op in ops {
            let next = op(cur)
            let nk = StateKey(down: next.down, followReleasable: probeFollowReleasable(next))
            if !visited.contains(nk) {
                queue.append(next)
            }
        }
    }
    check("exhaustive BFS: HostKeyboard invariants hold across all \(visited.count) reachable states", ok && visited.count > 20, detail)
}

func runKeyPropertyTests() {
    testKeyPipelineProperties()
    testAltTabProperty()
    testWinLLockProperty()
    testFollowOwnershipProperty()
    testHostKeyboardExhaustiveBFS()
}
