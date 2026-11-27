//
//  LiveKeysTests.swift
//  ArtemisUITests
//
//  Against a real, paired Apollo PC (ARTEMIS_LIVE_KEYS=<name>[/<app>]; skipped without it):
//  a session that sends the shortcuts people use, from the key row and from a hardware
//  keyboard, each step printed with its time ([live-keys]) so the script that runs this can
//  match Apollo's keyboard packets (min_log_level debug) to it. ARTEMIS_LIVE_KEYS_LOCK=YES
//  also sends Win+L, which locks the PC.
//

import XCTest

final class LiveKeysTests: XCTestCase {
    func testRealSessionGetsShortcuts() throws {
        let env = ProcessInfo.processInfo.environment
        guard let spec = env["ARTEMIS_LIVE_KEYS"], !spec.isEmpty else {
            throw XCTSkip("set ARTEMIS_LIVE_KEYS=<name>[/<app>]")
        }
        let named = spec.split(separator: "/").map(String.init)
        let name = named[0]
        let appName = named.count > 1 ? named[1] : "Desktop"
        let lock = env["ARTEMIS_LIVE_KEYS_LOCK"] == "YES"
        let dir = env["ARTEMIS_SHOT_DIR"] ?? ""
        func shot(_ label: String) {
            let screenshot = XCUIScreen.main.screenshot()
            let attachment = XCTAttachment(screenshot: screenshot)
            attachment.name = label
            attachment.lifetime = .keepAlways
            add(attachment)
            if !dir.isEmpty {
                try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("live-keys-\(label).png"))
            }
        }
        func step(_ text: String) {
            print("[live-keys] \(ISO8601DateFormatter().string(from: Date())) \(text)")
        }

        let app = XCUIApplication()
        app.launchArguments = ["-ArtemisDemo", "NO", "-ArtemisQuitAppAfterSession", "YES"]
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
        game.tap()
        // The app that's already running: join it
        let resume = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Resume'")).firstMatch
        if resume.waitForExistence(timeout: 5) { resume.tap() }

        let disconnect = app.buttons["bar.disconnect"]
        if !disconnect.waitForExistence(timeout: 60), app.buttons["bar.unfold"].exists {
            app.buttons["bar.unfold"].tap()
        }
        XCTAssertTrue(disconnect.waitForExistence(timeout: 10), "the session didn't start")
        sleep(5)
        shot("1-session")

        step("hardware Option+Tab (Alt+Tab)")
        app.typeKey(XCUIKeyboardKey.tab, modifierFlags: .option)
        sleep(2)

        if !app.buttons["bar.keyboard"].exists, app.buttons["bar.unfold"].exists { app.buttons["bar.unfold"].tap() }
        app.buttons["bar.keyboard"].tap()
        XCTAssertTrue(app.buttons["key.Esc"].waitForExistence(timeout: 5), "the keyboard didn't open")
        sleep(1)
        if app.buttons["Continue"].exists { app.buttons["Continue"].tap() }

        step("key row: Alt locked, Tab, Tab, Alt unlocked")
        app.buttons["key.Alt"].doubleTap()
        sleep(1)
        app.buttons["key.Tab"].tap()
        sleep(1)
        shot("2-switcher")
        app.buttons["key.Tab"].tap()
        sleep(1)
        app.buttons["key.Alt"].tap()
        sleep(2)
        shot("3-switched")

        if lock {
            step("key row: Win, then a typed l (Win+L)")
            app.buttons["key.Win"].tap()
            if app.keys["l"].exists { app.keys["l"].tap() } else { app.typeText("l") }
            sleep(5)
            shot("4-after-win-l")
            step("hardware Command+L (Win+L)")
            app.typeKey("l", modifierFlags: .command)
            sleep(5)
        }
        step("done")

        if !disconnect.exists, app.buttons["bar.unfold"].exists { app.buttons["bar.unfold"].tap() }
        disconnect.tap()
        sleep(3)
        app.terminate()
    }
}
