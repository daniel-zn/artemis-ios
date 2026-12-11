//
//  LiveSoundTests.swift
//  ArtemisUITests
//
//  Against a real, paired Apollo PC (ARTEMIS_LIVE_SOUND=<name>[/<app>][@<seconds>]; skipped
//  without it): the PC's sound reaches the speaker in a real session, through SessionAudio's
//  engine (the only audio path since SDL went), with the microphone off and with it on (the
//  test tone in its place, voice processing on). Reads the session's sound counters from the
//  desktop's accessibility value: frames arrived from the decoder and taken by the speaker.
//

import XCTest

final class LiveSoundTests: XCTestCase {
    /// The PC's sound plays in a session without the microphone (playback-only audio session).
    func testRealSessionPlaysSound() throws {
        try runSession(microphone: false)
    }

    /// The PC's sound plays while the microphone goes to the PC (voice processing engine).
    func testRealSessionPlaysSoundWithMicrophone() throws {
        try runSession(microphone: true)
    }

    private func runSession(microphone: Bool) throws {
        guard let spec = ProcessInfo.processInfo.environment["ARTEMIS_LIVE_SOUND"], !spec.isEmpty else {
            throw XCTSkip("set ARTEMIS_LIVE_SOUND=<name>[/<app>][@<seconds>]")
        }
        let timed = spec.split(separator: "@").map(String.init)
        let named = timed[0].split(separator: "/").map(String.init)
        let name = named[0]
        let appName = named.count > 1 ? named[1] : "Desktop"
        let seconds = timed.count > 1 ? UInt32(timed[1]) ?? 20 : 20
        let tag = microphone ? "mic" : "nomic"

        let app = XCUIApplication()
        app.launchArguments = ["-ArtemisDemo", "NO", "-ArtemisQuitAppAfterSession", "YES",
                               "-ArtemisMicrophoneEnabled", microphone ? "YES" : "NO"]
            + (microphone ? ["-ArtemisTestMicTone", "YES"] : [])
        app.launch()
        XCUIDevice.shared.orientation = .portrait
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if springboard.alerts.buttons["Allow"].waitForExistence(timeout: 5) {
            springboard.alerts.buttons["Allow"].tap()
        }

        // With one paired PC the app opens its apps by itself; otherwise the PC's row is tapped
        let row = app.buttons["computer.\(name)"]
        let anyGame = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'game.'")).firstMatch
        let deadline = Date().addingTimeInterval(90)
        while !row.exists && !anyGame.exists && Date() < deadline { sleep(1) }
        if !anyGame.exists {
            XCTAssertTrue(row.exists, "\(name) didn't show up")
            let online = NSPredicate(format: "NOT (label CONTAINS 'Connecting') AND NOT (label CONTAINS 'Offline')")
            _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: online, object: row)], timeout: 60)
            row.tap()
        }
        var game = app.buttons["game.\(appName)"]
        if !game.waitForExistence(timeout: 30) {
            game = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'game.'")).firstMatch
        }
        XCTAssertTrue(game.exists, "no apps on \(name) (paired?)")
        print("[live-sound \(tag)] app: \(game.identifier)")
        game.tap()

        let desktop = app.otherElements["desktop"]
        XCTAssertTrue(desktop.waitForExistence(timeout: 60), "the session didn't open")
        if microphone {
            XCTAssertTrue(app.buttons["bar.microphone"].waitForExistence(timeout: 30), "the session has no microphone")
        }
        print("[live-sound \(tag)] \(Date()) session up")
        sleep(seconds)
        // A layout pass refreshes the desktop's accessibility value
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        let line = (desktop.value as? String ?? "").components(separatedBy: "\n").first ?? ""
        let sound = Self.sound(line)
        print("[live-sound \(tag)] sound \(sound.arrived) arrived \(sound.played) played \(sound.dropped) dropped peak \(sound.peak); \(line.range(of: #"microphone \w+ · mic packets \d+"#, options: .regularExpression).map { String(line[$0]) } ?? "")")
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "live-sound-\(tag)"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        // 48 kHz: at least half the session's length must have reached the speaker
        let expected = Int(seconds) * 48000
        XCTAssertGreaterThan(sound.arrived, expected / 2, "the PC's sound didn't arrive")
        XCTAssertGreaterThan(sound.played, expected / 2, "the speaker didn't take the PC's sound")
        XCTAssertLessThan(sound.dropped, sound.arrived / 10, "too much of the PC's sound was dropped")
        if microphone {
            let packets = line.range(of: #"mic packets (\d+)"#, options: .regularExpression)
                .flatMap { Int(line[$0].split(separator: " ").last ?? "") } ?? 0
            XCTAssertGreaterThan(packets, Int(seconds) * 25, "the microphone wasn't sent alongside the sound")
        }

        app.buttons["bar.disconnect"].tap()
        XCTAssertTrue(game.waitForExistence(timeout: 30) || row.waitForExistence(timeout: 5), "the session didn't end")
        sleep(2)
        app.terminate()
    }

    private static func sound(_ line: String) -> (arrived: Int, played: Int, dropped: Int, peak: Int) {
        guard let range = line.range(of: #"sound \d+ arrived \d+ played \d+ dropped peak \d+"#, options: .regularExpression) else {
            return (-1, -1, -1, -1)
        }
        let n = line[range].split(separator: " ").compactMap { Int($0) }
        return (n[0], n[1], n[2], n[3])
    }
}
