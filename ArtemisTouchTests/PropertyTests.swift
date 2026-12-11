//
//  PropertyTests.swift
//  ArtemisTouchTests
//
//  Property-based tests for TouchInterpreter (Artemis/Desktop/TouchInterpreter.swift):
//  guards left mouse button balance across arbitrary 1-4 finger sequences (including
//  tap-then-touch escalating to 3+ fingers), instantaneous ghost touches, and scroll
//  momentum direction under random swipes and lift roll-backs.
//

import CoreGraphics
import Foundation

private struct TouchPRNG {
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

    mutating func double(in range: ClosedRange<Double>) -> Double {
        let u = Double(next() & 0xFFFF_FFFF) / Double(UInt32.max)
        return range.lowerBound + u * (range.upperBound - range.lowerBound)
    }

    mutating func bool() -> Bool { (next() & 1) == 1 }
}

private final class Token {}

/// Tracks left/right/middle mouse button down/up balance on TouchInterpreterDelegate.
private final class BalanceDelegate: TouchInterpreterDelegate {
    var mode: PointerMode = .trackpad
    var isZoomed = false
    var leftDownCount = 0
    var leftUpCount = 0
    var leftCurrentlyDown = false
    var doublePress = false
    var strayRelease = false
    var scrollSum = CGVector.zero
    var momentum: CGVector?

    func pointerMode(onTrackpadArea: Bool) -> PointerMode { onTrackpadArea ? .trackpad : mode }
    func movePointer(by delta: CGVector, interval: TimeInterval) {}
    func movePointer(to desktop: CGPoint) {}
    func desktopPoint(at location: CGPoint) -> CGPoint? { CGPoint(x: location.x / 400, y: location.y / 800) }
    func setButton(_ button: MouseButton, down: Bool) {
        if button == .left {
            if down {
                if leftCurrentlyDown { doublePress = true }
                leftCurrentlyDown = true
                leftDownCount += 1
            } else {
                if !leftCurrentlyDown { strayRelease = true }
                leftCurrentlyDown = false
                leftUpCount += 1
            }
        }
    }
    func click(_ button: MouseButton) {}
    func scroll(by delta: CGVector) { scrollSum.dx += delta.dx; scrollSum.dy += delta.dy }
    func startMomentum(velocity: CGVector) { momentum = velocity }
    func stopMomentum() {}
    func zoom(by factor: CGFloat, around location: CGPoint) {}
    func pan(by delta: CGVector) {}
    func resetZoom() { isZoomed = false }
    func toggleKeyboard() {}
    func haptic(_ style: TouchHaptic) {}
}

/// Verifies that after any random sequence of 1..4 finger gestures and timer firings, the left mouse button is never stuck down.
func testTouchButtonBalanceProperty() {
    var rng = TouchPRNG(state: 0x70C4_BA11)
    var ok = true
    var detail = ""

    for trial in 0..<250 {
        let interpreter = TouchInterpreter()
        let delegate = BalanceDelegate()
        delegate.mode = rng.bool() ? .trackpad : .direct
        delegate.isZoomed = rng.bool()
        interpreter.delegate = delegate

        var scheduled: [(at: Double, work: DispatchWorkItem)] = []
        var now = 0.0
        interpreter.schedule = { delay, work in
            scheduled.append((now + delay, work))
        }
        func fireDue(upTo t: Double) {
            scheduled.sort { $0.at < $1.at }
            while let first = scheduled.first, first.at <= t {
                scheduled.removeFirst()
                if !first.work.isCancelled { first.work.perform() }
            }
        }

        let tokens = (0..<5).map { _ in Token() }
        var active: [(token: Token, loc: CGPoint)] = []
        let gestures = rng.int(in: 2..<10)

        for _ in 0..<gestures {
            let steps = rng.int(in: 2..<12)
            for _ in 0..<steps {
                now += rng.double(in: 0.01...0.18)
                fireDue(upTo: now)
                let action = rng.int(in: 0..<5)
                switch action {
                case 0, 1:
                    // Add 1..3 new fingers simultaneously
                    let free = tokens.filter { t in !active.contains { $0.token === t } }
                    if !free.isEmpty {
                        let addCount = min(free.count, rng.int(in: 1..<4))
                        var batch: [TouchSample] = []
                        for i in 0..<addCount {
                            let loc = CGPoint(x: rng.double(in: 20...380), y: rng.double(in: 20...780))
                            active.append((free[i], loc))
                            batch.append(TouchSample(id: ObjectIdentifier(free[i]), location: loc,
                                                     desktop: CGPoint(x: loc.x / 400, y: loc.y / 800), time: now))
                        }
                        interpreter.began(batch, onTrackpadArea: rng.bool())
                    }
                case 2:
                    // Move active fingers
                    if !active.isEmpty {
                        var batch: [TouchSample] = []
                        for i in 0..<active.count {
                            let dx = rng.double(in: -30...30)
                            let dy = rng.double(in: -30...30)
                            let loc = CGPoint(x: active[i].loc.x + dx, y: active[i].loc.y + dy)
                            active[i].loc = loc
                            batch.append(TouchSample(id: ObjectIdentifier(active[i].token), location: loc,
                                                     desktop: CGPoint(x: loc.x / 400, y: loc.y / 800), time: now))
                        }
                        interpreter.moved(batch)
                    }
                case 3:
                    // End 1..all active fingers
                    if !active.isEmpty {
                        let dropCount = rng.int(in: 1..<(active.count + 1))
                        var batch: [TouchSample] = []
                        for _ in 0..<dropCount {
                            let idx = rng.int(in: 0..<active.count)
                            let item = active.remove(at: idx)
                            batch.append(TouchSample(id: ObjectIdentifier(item.token), location: item.loc,
                                                     desktop: CGPoint(x: item.loc.x / 400, y: item.loc.y / 800), time: now))
                        }
                        interpreter.ended(batch)
                    }
                default:
                    // Instantaneous ghost touch beside an active finger
                    if !active.isEmpty, let free = tokens.first(where: { t in !active.contains { $0.token === t } }) {
                        let loc = CGPoint(x: rng.double(in: 20...380), y: rng.double(in: 20...780))
                        let s = TouchSample(id: ObjectIdentifier(free), location: loc,
                                            desktop: CGPoint(x: loc.x / 400, y: loc.y / 800), time: now)
                        interpreter.began([s], onTrackpadArea: false)
                        interpreter.ended([s])
                    }
                }
            }
            // Lift all remaining fingers at end of gesture
            if !active.isEmpty {
                now += rng.double(in: 0.01...0.1)
                fireDue(upTo: now)
                let batch = active.map {
                    TouchSample(id: ObjectIdentifier($0.token), location: $0.loc,
                                desktop: CGPoint(x: $0.loc.x / 400, y: $0.loc.y / 800), time: now)
                }
                active.removeAll()
                interpreter.ended(batch)
            }
            // Sometimes cancel mid-stream, otherwise let timers fire
            if rng.int(in: 0..<6) == 0 {
                interpreter.cancelled()
            }
        }

        // Advance clock past all pending timers
        now += 2.0
        fireDue(upTo: now)

        if delegate.leftCurrentlyDown || delegate.leftDownCount != delegate.leftUpCount {
            ok = false
            detail = "trial \(trial): left button stuck! down=\(delegate.leftDownCount) up=\(delegate.leftUpCount) currentlyDown=\(delegate.leftCurrentlyDown)"
            break
        }
        if delegate.doublePress || delegate.strayRelease {
            ok = false
            detail = "trial \(trial): unbalanced button transition doublePress=\(delegate.doublePress) strayRelease=\(delegate.strayRelease)"
            break
        }
    }
    check("property: random 1-4 finger gestures never leave left mouse button stuck down (250 trials)", ok, detail)
}

/// Verifies tap-then-touch escalating directly to 3 or 4 fingers releases the tap's left mouse button cleanly.
func testTapThenMultiFingerEscalation() {
    for extraFingers in [2, 3] {
        let interpreter = TouchInterpreter()
        let delegate = BalanceDelegate()
        delegate.mode = .trackpad
        interpreter.delegate = delegate
        var scheduled: [(at: Double, work: DispatchWorkItem)] = []
        var now = 0.0
        interpreter.schedule = { delay, work in scheduled.append((now + delay, work)) }

        let f1 = Token(), f2 = Token(), f3 = Token(), f4 = Token()
        let p = CGPoint(x: 100, y: 200)
        // Quick tap: arms tapButtonDown = true
        interpreter.began([TouchSample(id: ObjectIdentifier(f1), location: p, desktop: nil, time: now)], onTrackpadArea: true)
        now += 0.05
        interpreter.ended([TouchSample(id: ObjectIdentifier(f1), location: p, desktop: nil, time: now)])
        // Touch again before tapReleaseDelay: cancels pendingRelease, sets tapThenTouch = true
        now += 0.05
        interpreter.began([TouchSample(id: ObjectIdentifier(f1), location: p, desktop: nil, time: now)], onTrackpadArea: true)
        // 2 or 3 more fingers land together -> beginThree() or ignored (>3)
        now += 0.02
        let extra = extraFingers == 2 ? [f2, f3] : [f2, f3, f4]
        interpreter.began(extra.map { TouchSample(id: ObjectIdentifier($0), location: p, desktop: nil, time: now) }, onTrackpadArea: true)
        // All fingers lift
        now += 0.05
        interpreter.ended(([f1] + extra).map { TouchSample(id: ObjectIdentifier($0), location: p, desktop: nil, time: now) })
        // Fire any remaining timers
        for item in scheduled where !item.work.isCancelled { item.work.perform() }

        check("tap-then-touch escalating to \(extraFingers + 1) fingers releases left button",
              !delegate.leftCurrentlyDown && delegate.leftDownCount == delegate.leftUpCount,
              "down=\(delegate.leftDownCount) up=\(delegate.leftUpCount) stuck=\(delegate.leftCurrentlyDown)")
    }
}

/// Verifies two-finger scroll momentum never opposes the swipe direction across random distances, speeds, and lift roll-backs.
func testScrollMomentumDirectionProperty() {
    var rng = TouchPRNG(state: 0x5C80_1105)
    var ok = true
    var detail = ""

    for trial in 0..<120 {
        let axisIdx = rng.int(in: 0..<4)
        let axis = axes[axisIdx].1
        let distance = CGFloat(rng.double(in: 40...220))
        let duration = rng.double(in: 0.12...0.9)
        let roll = CGFloat(rng.double(in: 0...12))
        let rollFrames = rng.int(in: 1..<4)
        let hz = rng.bool() ? 120.0 : 60.0
        let c = Case(name: "rand \(trial)", distance: distance, duration: duration, easeOut: rng.bool(),
                     aDown: 0, bDown: rng.double(in: 0...0.04), aUp: 0.01, bUp: rng.double(in: 0.01...0.08),
                     roll: roll, rollFrames: rollFrames, hz: hz)
        let t0 = 0.02, t1 = t0 + c.duration
        let frame = 1 / c.hz
        let lift = min(t1 + c.aUp, t1 + c.bUp)
        let rollSteps = c.roll < 0.5 ? [] : (1...c.rollFrames).map { (lift - Double($0) * frame, c.roll / CGFloat(c.rollFrames)) }
        func path(_ start: CGPoint, down: Double, up: Double) -> FingerPath {
            FingerPath(down: t0 + down, up: t1 + up,
                       at: swipe(from: start, axis: axis, distance: c.distance, t0: t0, t1: t1, easeOut: c.easeOut, rolls: rollSteps))
        }
        let recorder = play([path(CGPoint(x: 180, y: 300), down: c.aDown, up: c.aUp),
                             path(CGPoint(x: 230, y: 305), down: c.bDown, up: c.bUp)], hz: c.hz)
        let momentum = recorder.momentum.map { $0.dx * axis.dx + $0.dy * axis.dy } ?? 0
        if momentum < 0 {
            ok = false; detail = "trial \(trial): momentum \(momentum) opposed swipe (dist=\(distance), roll=\(roll))"; break
        }
    }
    check("property: two-finger scroll momentum never opposes swipe direction (120 trials)", ok, detail)
}

func runTouchPropertyTests() {
    testTapThenMultiFingerEscalation()
    testTouchButtonBalanceProperty()
    testScrollMomentumDirectionProperty()
}
