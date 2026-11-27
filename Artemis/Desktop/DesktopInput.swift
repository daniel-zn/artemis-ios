//
//  DesktopInput.swift
//  Artemis
//
//  Where the desktop controls' input goes: the PC, through Moonlight's input calls
//  (MoonlightDesktopInput), or a list of events for the demo desktop and the UI tests
//  (RecordingDesktopInput).
//

import Foundation
import UIKit

enum MouseButton: CaseIterable {
    case left, right, middle

    var moonlight: Int32 {
        switch self {
        case .left: BUTTON_LEFT
        case .right: BUTTON_RIGHT
        case .middle: BUTTON_MIDDLE
        }
    }

    var name: String {
        switch self {
        case .left: "left"
        case .right: "right"
        case .middle: "middle"
        }
    }
}

/// What the gestures and keys produce.
protocol DesktopInput: AnyObject {
    /// The pointer to a position on the desktop, in the stream's pixels.
    func movePointer(x: Int, y: Int, width: Int, height: Int)
    func setButton(_ button: Int32, down: Bool)
    /// A press and release.
    func click(_ button: Int32)
    /// High-resolution scroll amounts (120 = one wheel notch): positive scrolls up / right.
    func scroll(vertical: Int, horizontal: Int)
    /// Keys down and up, in order (HostKeyboard makes them).
    func keys(_ events: [HostKeyEvent])
    /// A key stroke (HostKeyboard.stroke): its press, a moment, its release.
    func keyStroke(press: [HostKeyEvent], release: [HostKeyEvent])
    /// Unicode text the PC types as is.
    func text(_ text: String)
    /// The on-screen gamepad: an Xbox controller arrives on the PC, takes its states, and goes.
    func gamepadConnect()
    func gamepad(_ state: GamepadState)
    func gamepadDisconnect()
}

/// A gamepad's state as Moonlight sends it: button flags, triggers 0–255, sticks
/// −32768…32767 with up positive.
@objc(ArtemisGamepadState)
final class GamepadState: NSObject {
    let buttons: UInt32
    let leftTrigger: UInt8
    let rightTrigger: UInt8
    let leftX: Int16, leftY: Int16
    let rightX: Int16, rightY: Int16

    init(buttons: UInt32, leftTrigger: UInt8, rightTrigger: UInt8, leftX: Int16, leftY: Int16, rightX: Int16, rightY: Int16) {
        self.buttons = buttons
        self.leftTrigger = leftTrigger
        self.rightTrigger = rightTrigger
        self.leftX = leftX
        self.leftY = leftY
        self.rightX = rightX
        self.rightY = rightY
    }
}

/// The PC, through moonlight-common-c. One serial queue keeps the events in order and
/// spaces a click's press and release, as upstream's touch handlers did.
@objc(MoonlightDesktopInput)
final class MoonlightDesktopInput: NSObject, DesktopInput {
    private let queue = DispatchQueue(label: "artemis.input", qos: .userInteractive)
    /// The session's controllers, which the on-screen gamepad joins (StreamFrameViewController).
    @objc weak var controllers: ControllerSupport?

    /// Ctrl+C or Ctrl+X: the shared clipboard fetches the PC's copy shortly after (StreamClipboard).
    private static func noteCopy(_ events: [HostKeyEvent]) {
        guard events.contains(where: { $0.down && $0.modifiers & Modifier.ctrl.flag != 0
                                       && ($0.keyCode == KeyCode.letter("c") || $0.keyCode == KeyCode.letter("x")) }) else { return }
        NotificationCenter.default.post(name: .artemisCopyKeySent, object: nil)
    }

    private static func send(_ events: [HostKeyEvent]) {
        for event in events {
            LiSendKeyboardEvent2(Int16(bitPattern: event.keyCode), CChar(event.down ? KEY_ACTION_DOWN : KEY_ACTION_UP),
                                 CChar(bitPattern: event.modifiers), CChar(event.nonNormalized ? SS_KBE_FLAG_NON_NORMALIZED : 0))
        }
    }

    func movePointer(x: Int, y: Int, width: Int, height: Int) {
        queue.async {
            LiSendMousePositionEvent(Int16(clamping: x), Int16(clamping: y), Int16(clamping: width), Int16(clamping: height))
        }
    }

    func setButton(_ button: Int32, down: Bool) {
        queue.async {
            LiSendMouseButtonEvent(CChar(down ? BUTTON_ACTION_PRESS : BUTTON_ACTION_RELEASE), button)
        }
    }

    func click(_ button: Int32) {
        queue.async {
            LiSendMouseButtonEvent(CChar(BUTTON_ACTION_PRESS), button)
            usleep(30_000)
            LiSendMouseButtonEvent(CChar(BUTTON_ACTION_RELEASE), button)
        }
    }

    func scroll(vertical: Int, horizontal: Int) {
        queue.async {
            if vertical != 0 { LiSendHighResScrollEvent(Int16(clamping: vertical)) }
            if horizontal != 0 { LiSendHighResHScrollEvent(Int16(clamping: horizontal)) }
        }
    }

    func keys(_ events: [HostKeyEvent]) {
        Self.noteCopy(events)
        queue.async { Self.send(events) }
    }

    func keyStroke(press: [HostKeyEvent], release: [HostKeyEvent]) {
        Self.noteCopy(press)
        queue.async {
            Self.send(press)
            usleep(30_000)
            Self.send(release)
        }
    }

    func text(_ text: String) {
        queue.async {
            var utf8 = Array(text.utf8)
            utf8.withUnsafeMutableBufferPointer { buffer in
                buffer.baseAddress?.withMemoryRebound(to: CChar.self, capacity: buffer.count) { pointer in
                    _ = LiSendUtf8TextEvent(pointer, UInt32(buffer.count))
                }
            }
        }
    }

    // ControllerSupport numbers the gamepad among the connected controllers, under its lock
    func gamepadConnect() {
        controllers?.connectVirtualGamepad()
    }

    func gamepad(_ state: GamepadState) {
        controllers?.sendVirtualGamepadButtons(state.buttons, leftTrigger: state.leftTrigger, rightTrigger: state.rightTrigger,
                                               leftStickX: state.leftX, leftStickY: state.leftY,
                                               rightStickX: state.rightX, rightStickY: state.rightY)
    }

    func gamepadDisconnect() {
        controllers?.disconnectVirtualGamepad()
    }
}

/// The demo desktop's input: a list of events in a compact text form, shown to the UI
/// tests as the desktop's accessibility value.
final class RecordingDesktopInput: NSObject, DesktopInput {
    private(set) var events: [String] = []
    var onChange: (() -> Void)?

    private func record(_ event: String) {
        events.append(event)
        onChange?()
    }

    func movePointer(x: Int, y: Int, width: Int, height: Int) {
        record("move \(x) \(y)")
    }

    func setButton(_ button: Int32, down: Bool) {
        record("\(down ? "down" : "up") \(Self.name(button))")
    }

    func click(_ button: Int32) {
        setButton(button, down: true)
        setButton(button, down: false)
    }

    func scroll(vertical: Int, horizontal: Int) {
        record("scroll \(vertical) \(horizontal)")
    }

    func keys(_ events: [HostKeyEvent]) {
        for event in events { record("\(event.down ? "keydown" : "keyup") \(Self.hex(event.keyCode))") }
    }

    /// "key <code>" with the modifiers pressed around it ("+ctrl"); ones already down aren't listed.
    func keyStroke(press: [HostKeyEvent], release: [HostKeyEvent]) {
        guard let key = press.last else { return }
        let held = press.dropLast().compactMap { Modifier(keyCode: $0.keyCode) }.map { "+\($0.rawValue)" }
        record((["key \(Self.hex(key.keyCode))"] + held).joined(separator: " "))
    }

    func text(_ text: String) {
        record("text \(text)")
    }

    func gamepadConnect() {
        record("gamepad connect")
    }

    func gamepad(_ state: GamepadState) {
        record(String(format: "gamepad 0x%04X lt %d rt %d ls %d %d rs %d %d", state.buttons, state.leftTrigger, state.rightTrigger,
                      state.leftX, state.leftY, state.rightX, state.rightY))
    }

    func gamepadDisconnect() {
        record("gamepad disconnect")
    }

    /// Something else the demo wants the tests to see (a controller's state going to the PC).
    func note(_ event: String) {
        record(event)
    }

    private static func name(_ button: Int32) -> String {
        MouseButton.allCases.first { $0.moonlight == button }?.name ?? "\(button)"
    }

    private static func hex(_ code: UInt16) -> String {
        String(format: "0x%02X", code)
    }
}
