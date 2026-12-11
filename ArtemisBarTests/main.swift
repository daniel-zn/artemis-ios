// SPDX-License-Identifier: GPL-3.0-or-later
//
// Property-based tests for FloatingBarLayout: the glass control bar never moves without a user
// drag, stays within the screen margins, stays clear of the camera housing, and clamps idempotently.

import CoreGraphics
import Foundation

private struct SplitMix64 {
    var state: UInt64
    init(seed: UInt64) { self.state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }
    mutating func nextDouble(_ lo: Double, _ hi: Double) -> Double {
        let u = Double(next() >> 11) / Double(1 << 53)
        return lo + u * (hi - lo)
    }
    mutating func nextInt(_ bound: Int) -> Int { Int(next() % UInt64(bound)) }
    mutating func nextBool() -> Bool { (next() & 1) == 1 }
}

private var passed = 0
private var failed = 0

private func check(_ condition: Bool, _ message: String) {
    if !condition {
        fputs("FAIL: \(message)\n", stderr)
        failed += 1
    }
}

private func test(_ name: String, _ body: () -> Void) {
    let before = failed
    body()
    if failed == before {
        passed += 1
        print("  ok  \(name)")
    } else {
        print("FAIL  \(name)")
    }
}

/// Property: once placed (default or dragged), the floating bar never moves across any sequence of non-drag layout queries.
func testBarNeverMovesWithoutDrag() {
    var rng = SplitMix64(seed: 0xB4A10001)
    for trial in 0..<250 {
        let initial: CGPoint? = rng.nextBool()
            ? CGPoint(x: rng.nextDouble(0.05, 0.95), y: rng.nextDouble(0.05, 0.95))
            : nil
        var layout = FloatingBarLayout(center: initial)
        let bounds = CGSize(width: rng.nextDouble(568, 1366), height: rng.nextDouble(320, 1024))
        let barSize = CGSize(width: rng.nextBool() ? 260 : 52, height: 52)
        let defaultPos = CGPoint(x: 0.5, y: 0.18)
        let housing: BarHousingEdge? = [nil, .minX, .maxX][rng.nextInt(3)]
        let leftInset: CGFloat = housing == .minX ? CGFloat(rng.nextDouble(44, 62)) : 0
        let rightInset: CGFloat = housing == .maxX ? CGFloat(rng.nextDouble(44, 62)) : 0

        func resolve() -> CGPoint {
            let wanted = layout.wantedCenter { defaultPos }
            return FloatingBarLayout.clampedCenter(
                CGPoint(x: wanted.x * bounds.width, y: wanted.y * bounds.height),
                barSize: barSize, bounds: bounds,
                leftInset: leftInset, rightInset: rightInset, housing: housing)
        }

        let baseline = resolve()
        // Random non-drag operations (repeated layouts, controller toggle simulations with varying
        // default candidates once moved) must not move the bar.
        if initial != nil {
            for _ in 0..<20 {
                let altDefault = CGPoint(x: rng.nextDouble(0, 1), y: rng.nextDouble(0, 1))
                let wanted = layout.wantedCenter { altDefault }
                let now = FloatingBarLayout.clampedCenter(
                    CGPoint(x: wanted.x * bounds.width, y: wanted.y * bounds.height),
                    barSize: barSize, bounds: bounds,
                    leftInset: leftInset, rightInset: rightInset, housing: housing)
                check(abs(now.x - baseline.x) < 1e-6 && abs(now.y - baseline.y) < 1e-6,
                      "trial \(trial): bar moved without a drag (\(baseline) -> \(now))")
            }
        } else {
            for _ in 0..<10 {
                let now = resolve()
                check(abs(now.x - baseline.x) < 1e-6 && abs(now.y - baseline.y) < 1e-6,
                      "trial \(trial): unmoved bar drifted (\(baseline) -> \(now))")
            }
        }

        // After a real drag + endMove, the bar stays at the dragged location across all future non-drag layouts.
        let delta = CGSize(width: rng.nextDouble(-300, 300), height: rng.nextDouble(-200, 200))
        layout.move(translation: delta, currentMid: baseline, bounds: bounds)
        let afterMove = resolve()
        layout.endMove(clampedMid: afterMove, bounds: bounds)
        for _ in 0..<15 {
            let altDefault = CGPoint(x: rng.nextDouble(0, 1), y: rng.nextDouble(0, 1))
            let wanted = layout.wantedCenter { altDefault }
            let now = FloatingBarLayout.clampedCenter(
                CGPoint(x: wanted.x * bounds.width, y: wanted.y * bounds.height),
                barSize: barSize, bounds: bounds,
                leftInset: leftInset, rightInset: rightInset, housing: housing)
            check(abs(now.x - afterMove.x) < 1e-6 && abs(now.y - afterMove.y) < 1e-6,
                  "trial \(trial): bar moved after drag ended (\(afterMove) -> \(now))")
        }
    }
}

/// Property: clampedCenter keeps the bar within screen margins, clear of the camera housing, and is idempotent.
func testBarClampingAndHousingInvariants() {
    var rng = SplitMix64(seed: 0xB4A10002)
    for trial in 0..<500 {
        let bounds = CGSize(width: rng.nextDouble(568, 1366), height: rng.nextDouble(320, 1024))
        let barSize = CGSize(width: rng.nextDouble(44, 340), height: rng.nextDouble(40, 64))
        let housing: BarHousingEdge? = [nil, .minX, .maxX][rng.nextInt(3)]
        let leftInset = CGFloat(rng.nextDouble(0, 68))
        let rightInset = CGFloat(rng.nextDouble(0, 68))
        let wanted = CGPoint(x: rng.nextDouble(-500, bounds.width + 500),
                             y: rng.nextDouble(-500, bounds.height + 500))

        let c = FloatingBarLayout.clampedCenter(
            wanted, barSize: barSize, bounds: bounds,
            leftInset: leftInset, rightInset: rightInset, housing: housing)

        let halfW = barSize.width / 2
        let halfH = barSize.height / 2
        let margin = FloatingBarLayout.edgeMargin

        // Stays within vertical margins whenever the screen is tall enough.
        if bounds.height >= barSize.height + 2 * margin {
            check(c.y - halfH >= margin - 1e-6 && c.y + halfH <= bounds.height - margin + 1e-6,
                  "trial \(trial): vertical bounds violated: c=\(c) bar=\(barSize) bounds=\(bounds)")
        }

        // Stays within horizontal margins and clear of the camera housing when beside it.
        let besideHousing = abs(c.y - bounds.height / 2) < halfH + FloatingBarLayout.housingHalfHeight
        let reqLeft = housing == .minX && besideHousing ? max(leftInset, margin) : margin
        let reqRight = housing == .maxX && besideHousing ? max(rightInset, margin) : margin
        if bounds.width >= barSize.width + reqLeft + reqRight {
            check(c.x - halfW >= reqLeft - 1e-6 && c.x + halfW <= bounds.width - reqRight + 1e-6,
                  "trial \(trial): horizontal/housing bounds violated: c=\(c) req=(\(reqLeft),\(reqRight))")
        }

        // Idempotence: clamping an already-clamped centre returns the exact same point.
        let c2 = FloatingBarLayout.clampedCenter(
            c, barSize: barSize, bounds: bounds,
            leftInset: leftInset, rightInset: rightInset, housing: housing)
        check(abs(c2.x - c.x) < 1e-6 && abs(c2.y - c.y) < 1e-6,
              "trial \(trial): clampedCenter not idempotent (\(c) -> \(c2))")
    }
}

test("bar never moves without drag", testBarNeverMovesWithoutDrag)
test("bar clamping and housing invariants", testBarClampingAndHousingInvariants)

if failed > 0 {
    fputs("\n\(failed) failure(s), \(passed) passed\n", stderr)
    exit(1)
}
print("\nAll \(passed) bar property tests passed.")
