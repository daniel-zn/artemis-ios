// SPDX-License-Identifier: GPL-3.0-or-later
//
//  AudioPropertyTests.swift
//  ArtemisAudioTests
//
//  Exhaustive BFS model check of AudioRecovery and property-based tests of AudioRing.
//

import Foundation
import Testing
@testable import ArtemisAudio

private struct AudioPRNG {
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
}

struct AudioPropertyTests {
    /// Guards that a failed rebuild after interruptionEnded still restores the audio session on retry or route change.
    @Test func interruptionEndedKeepsSessionInvalidUntilStarted() {
        var r = AudioRecovery()
        let t0 = Date(timeIntervalSinceReferenceDate: 1000)
        r.setWanted(true)
        _ = r.started(at: t0)
        r.interruptionBegan()
        #expect(r.interruptionEnded() == .restoreSessionAndRebuild)
        guard case .retry(_, let token) = r.startFailed(at: t0 + 1) else {
            Issue.record("expected retry after startFailed")
            return
        }
        #expect(r.retryFired(token: token) == .restoreSessionAndRebuild)
        #expect(r.routeChanged() == .restoreSessionAndRebuild)
        _ = r.started(at: t0 + 2)
        #expect(!r.sessionInvalid)
    }

    /// Exhaustive BFS over AudioRecovery states verifying liveness (never stuck off when wanted) and sessionInvalid persistence.
    @Test func audioRecoveryExhaustiveBFS() {
        struct AbstractState: Hashable {
            let wanted: Bool
            let running: Bool
            let interrupted: Bool
            let sessionInvalid: Bool
            let needsRestore: Bool // ghost variable: interruptionEnded or mediaServicesReset happened since last started/unwanted
        }

        struct Node {
            var r: AudioRecovery
            var lastToken: Int
            var now: Date
            var needsRestore: Bool
        }

        let t0 = Date(timeIntervalSinceReferenceDate: 10_000)
        var visited: Set<AbstractState> = []
        var queue: [Node] = [Node(r: AudioRecovery(), lastToken: 0, now: t0, needsRestore: false)]
        var idx = 0

        while idx < queue.count {
            let cur = queue[idx]; idx += 1
            let key = AbstractState(wanted: cur.r.wanted, running: cur.r.running,
                                    interrupted: cur.r.interrupted, sessionInvalid: cur.r.sessionInvalid,
                                    needsRestore: cur.needsRestore)
            if visited.contains(key) { continue }
            visited.insert(key)

            // Invariant 1: when not wanted, engine cannot be running or interrupted or sessionInvalid
            if !cur.r.wanted {
                #expect(!cur.r.running)
                #expect(!cur.r.interrupted)
                #expect(!cur.r.sessionInvalid)
                #expect(!cur.needsRestore)
            }

            // Invariant 2: if session restoration is required, sessionInvalid must be true
            if cur.needsRestore {
                #expect(cur.r.sessionInvalid)
            }

            // Invariant 3: when wanted, not running, not interrupted -> routeChanged MUST trigger rebuild (never stuck off)
            if cur.r.wanted && !cur.r.running && !cur.r.interrupted {
                var probe = cur.r
                let act = probe.routeChanged()
                let expected: AudioRecovery.Action = cur.needsRestore ? .restoreSessionAndRebuild : .rebuild
                #expect(act == expected)
            }

            // Explore transitions
            func enqueue(_ next: Node) {
                let nk = AbstractState(wanted: next.r.wanted, running: next.r.running,
                                       interrupted: next.r.interrupted, sessionInvalid: next.r.sessionInvalid,
                                       needsRestore: next.needsRestore)
                if !visited.contains(nk) { queue.append(next) }
            }

            // setWanted(true / false)
            for w in [true, false] {
                var n = cur; n.r.setWanted(w)
                if !w { n.needsRestore = false }
                enqueue(n)
            }
            // started (only called by the audio host while wanted)
            if cur.r.wanted {
                var n = cur; n.now += 2; _ = n.r.started(at: n.now); n.needsRestore = false
                enqueue(n)
            }
            // stopped
            do {
                var n = cur; n.r.stopped()
                enqueue(n)
            }
            // startFailed
            do {
                var n = cur; n.now += 2
                if case .retry(let delay, let tok) = n.r.startFailed(at: n.now) {
                    #expect(delay >= 1 && delay <= 8)
                    n.lastToken = tok
                }
                enqueue(n)
            }
            // interruptionBegan
            do {
                var n = cur; n.r.interruptionBegan()
                enqueue(n)
            }
            // interruptionEnded
            do {
                var n = cur
                let act = n.r.interruptionEnded()
                if act == .restoreSessionAndRebuild { n.needsRestore = true }
                enqueue(n)
            }
            // mediaServicesReset
            do {
                var n = cur
                let act = n.r.mediaServicesReset()
                if act == .restoreSessionAndRebuild { n.needsRestore = true }
                enqueue(n)
            }
            // configurationChanged (past startup grace)
            do {
                var n = cur; n.now += 2
                let act = n.r.configurationChanged(engineGeneration: n.r.generation, at: n.now)
                if case .retry(_, let tok) = act { n.lastToken = tok }
                enqueue(n)
            }
            // retryFired
            do {
                var n = cur
                let act = n.r.retryFired(token: n.lastToken)
                if cur.needsRestore && act == .rebuild {
                    Issue.record("retryFired returned .rebuild when session restore was required")
                }
                enqueue(n)
            }
        }
        #expect(visited.count >= 8)
    }

    /// Property-based test for AudioRing: exact FIFO preservation, bounded count, and drop-newest on overflow.
    @Test func audioRingFIFOProperty() {
        var rng = AudioPRNG(state: 0xA0D1_0819)
        for _ in 0..<100 {
            let cap = rng.int(in: 1..<129)
            let ring = AudioRing<Int16>(capacity: cap)
            var model: [Int16] = []
            var nextVal: Int16 = 1

            for _ in 0..<150 {
                switch rng.int(in: 0..<5) {
                case 0, 1:
                    let n = rng.int(in: 0..<(cap + 16))
                    var src: [Int16] = []
                    src.reserveCapacity(n)
                    for _ in 0..<n {
                        src.append(nextVal)
                        nextVal &+= 1
                    }
                    let written = src.withUnsafeBufferPointer { ring.write($0) }
                    let expectedWritten = min(n, cap - model.count)
                    #expect(written == expectedWritten)
                    model.append(contentsOf: src.prefix(expectedWritten))
                case 2, 3:
                    let n = rng.int(in: 0..<(cap + 16))
                    var dst = [Int16](repeating: 0, count: n)
                    let read = dst.withUnsafeMutableBufferPointer { ring.read(into: $0) }
                    let expectedRead = min(n, model.count)
                    #expect(read == expectedRead)
                    #expect(Array(dst.prefix(read)) == Array(model.prefix(expectedRead)))
                    model.removeFirst(expectedRead)
                default:
                    ring.clear()
                    model.removeAll()
                }
                #expect(ring.count == model.count)
                #expect(ring.count >= 0 && ring.count <= cap)
            }
        }
    }
}
