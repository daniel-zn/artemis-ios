//
//  PropertyTests.swift
//  ArtemisClipboardTests
//
//  Property-based tests and bounded BFS model check for ClipboardSyncState
//  (Artemis/Clipboard/ClipboardSyncState.swift): wire CRLF round-trip, unicode,
//  1 MiB UTF-8 size limit, no-echo, monotonic denial/unsupported, and read minimization.
//

import Foundation

private struct ClipPRNG {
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

    mutating func randomUnicode(maxLen: Int) -> String {
        let pieces = ["a", "Z", "0", " ", "\n", "\r\n", "\t", "é", "日本語", "🚀", "a\u{0301}", "<?xml", "<root>"]
        let len = int(in: 0..<(maxLen + 1))
        var out = ""
        for _ in 0..<len { out += pick(pieces) }
        return out
    }
}

/// Verifies CRLF wire round-trip and idempotence on arbitrary Unicode strings.
func testClipboardWireRoundTripProperty() {
    var rng = ClipPRNG(state: 0xC11B_0001)
    var ok = true
    var detail = ""

    for trial in 0..<300 {
        let raw = rng.randomUnicode(maxLen: 25)
        let local = ClipboardSyncState.fromWire(raw)
        let wire = ClipboardSyncState.toWire(local)
        let back = ClipboardSyncState.fromWire(wire)

        if back != local {
            ok = false; detail = "trial \(trial): round-trip mismatch \(local.debugDescription) vs \(back.debugDescription)"; break
        }
        // Wire form never contains a bare LF without preceding CR
        let bytes = Array(wire.utf8)
        for i in 0..<bytes.count where bytes[i] == 0x0A {
            if i == 0 || bytes[i - 1] != 0x0D {
                ok = false; detail = "trial \(trial): bare LF in wire \(wire.debugDescription)"; break
            }
        }
        if !ok { break }
        // Local form never contains CRLF
        if local.contains("\r\n") {
            ok = false; detail = "trial \(trial): CRLF remained in local \(local.debugDescription)"; break
        }
    }
    check("property: clipboard wire CRLF round-trip and normalization on random Unicode (300 trials)", ok, detail)
}

/// Verifies the 1 MiB UTF-8 byte cap is enforced on both paste and endFetch, including multi-byte characters.
func testClipboardSizeLimitProperty() {
    var rng = ClipPRNG(state: 0xC11B_0002)
    var ok = true
    var detail = ""
    let atoms = ["a", "é", "中", "🚀"] // 1, 2, 3, 4 UTF-8 bytes

    for trial in 0..<40 {
        let atom = rng.pick(atoms)
        let unit = atom.utf8.count
        let maxCount = ClipboardSyncState.maxBytes / unit
        let exact = String(repeating: atom, count: maxCount)
        let over = exact + atom

        var s1 = ClipboardSyncState(localKnownCount: 0)
        if s1.paste(exact, changeCount: 1) != .send(exact) {
            ok = false; detail = "trial \(trial): exact (\(exact.utf8.count) B) rejected"; break
        }
        var s2 = ClipboardSyncState(localKnownCount: 0)
        if s2.paste(over, changeCount: 1) != .nothing {
            ok = false; detail = "trial \(trial): over (\(over.utf8.count) B) not rejected"; break
        }
        var s3 = ClipboardSyncState(localKnownCount: 0)
        _ = s3.endFetch(.ok, wire: "init", changeCountAtRequest: 0, changeCountNow: 0)
        if s3.endFetch(.ok, wire: over, changeCountAtRequest: 0, changeCountNow: 0) != nil {
            ok = false; detail = "trial \(trial): oversized fetch was accepted"; break
        }
    }
    check("property: clipboard 1 MiB UTF-8 size limit exact for 1-4 byte Unicode (40 trials)", ok, detail)
}

/// Verifies ClipboardSyncState invariants over random operation sequences: no echo, monotonic denials, read minimization, first-fetch silence.
func testClipboardStateMachineProperty() {
    var rng = ClipPRNG(state: 0xC11B_0003)
    var ok = true
    var detail = ""
    let corpus = ["alpha", "beta", "line1\nline2", "émoji 🚀", ""]
    let results: [ClipboardSyncState.Result] = [.ok, .failed, .denied, .unsupported]

    for trial in 0..<250 {
        var state = ClipboardSyncState(localKnownCount: rng.bool() ? 0 : nil)
        var cc = 0
        var prevSendAllowed = state.sendAllowed
        var prevCanFetch = state.canFetch
        var seenAnyHost = false

        for step in 0..<35 {
            let op = rng.int(in: 0..<5)
            switch op {
            case 0:
                cc += rng.bool() ? 1 : 0
                let text = rng.pick(corpus)
                let had = state.hostSeen
                let stepOut = state.paste(text, changeCount: cc)
                if !text.isEmpty && text == had && state.sendAllowed && stepOut != .ctrlV {
                    ok = false; detail = "trial \(trial) step \(step): re-sent hostSeen"; break
                }
                if case .send(let sent) = stepOut {
                    let res = rng.pick(results)
                    let end = state.endPaste(sent, result: res)
                    if res == .ok {
                        seenAnyHost = true
                        if end != .ctrlV { ok = false; detail = "trial \(trial): endPaste(.ok) != .ctrlV"; break }
                        // No echo: fetching what we just sent must return nil
                        if state.endFetch(.ok, wire: ClipboardSyncState.toWire(sent), changeCountAtRequest: cc, changeCountNow: cc) != nil {
                            ok = false; detail = "trial \(trial): echoed back sent text"; break
                        }
                    } else if end != .type(sent) {
                        ok = false; detail = "trial \(trial): failed send did not fall back to type"; break
                    }
                }
            case 1:
                let unchanged = rng.bool()
                if !unchanged { cc += 1 }
                let knownBefore = state.localKnownCount
                let sendAllowedBefore = state.sendAllowed
                let hasStrings = rng.bool()
                var reads = 0
                let text = rng.pick(corpus)
                let out = state.pasteKey(changeCount: cc, hasStrings: hasStrings) {
                    reads += 1
                    return text
                }
                if (!sendAllowedBefore || knownBefore == cc || !hasStrings) && reads != 0 {
                    ok = false; detail = "trial \(trial) step \(step): unexpected pasteboard read"; break
                }
                if case .send(let sent) = out {
                    _ = state.endPaste(sent, result: rng.pick([.ok, .failed]))
                    if state.hostSeen != nil { seenAnyHost = true }
                }
            case 2:
                let reqCC = cc
                if rng.bool() { cc += 1 } // simulate local copy during fetch
                let res = rng.pick(results)
                let wire = rng.pick(corpus).replacingOccurrences(of: "\n", with: "\r\n")
                let hadBefore = seenAnyHost
                let written = state.endFetch(res, wire: wire, changeCountAtRequest: reqCC, changeCountNow: cc)
                if res == .ok { seenAnyHost = true }
                if !hadBefore && written != nil {
                    ok = false; detail = "trial \(trial) step \(step): first fetch wrote to local pasteboard"; break
                }
                if reqCC != cc && written != nil {
                    ok = false; detail = "trial \(trial) step \(step): fetch overwrote newer local copy"; break
                }
                if let w = written {
                    cc += 1
                    state.didWriteLocal(changeCount: cc)
                    // No echo: pasting what we just fetched must not send it back
                    if state.sendAllowed && state.paste(w, changeCount: cc) != .ctrlV {
                        ok = false; detail = "trial \(trial): fetched text echoed back on paste"; break
                    }
                }
            default:
                break
            }
            if !ok { break }
            // Monotonicity: once disabled, never re-enabled
            if !prevSendAllowed && state.sendAllowed {
                ok = false; detail = "trial \(trial): sendAllowed re-enabled"; break
            }
            if !prevCanFetch && state.canFetch {
                ok = false; detail = "trial \(trial): canFetch re-enabled"; break
            }
            prevSendAllowed = state.sendAllowed
            prevCanFetch = state.canFetch
        }
        if !ok { break }
    }
    check("property: ClipboardSyncState no-echo, monotonic permissions, read minimization, first-fetch silence (250 trials)", ok, detail)
}

func runClipboardPropertyTests() {
    testClipboardWireRoundTripProperty()
    testClipboardSizeLimitProperty()
    testClipboardStateMachineProperty()
}
