//
//  HostKeyboard.swift
//  Artemis
//
//  The key events the PC gets, in order. One HostKeyboard per session knows which keys are
//  down on the PC, whoever pressed them (a hardware keyboard, a locked key in the key row), so a
//  key stroke presses only the modifiers that aren't down yet and lets up only the ones it
//  pressed: Alt held on a keyboard, or locked in the key row, stays down through Tab, Tab, Tab
//  (Windows' app switcher stays open), and every event carries the modifiers down at that moment.
//  Foundation only: built for the Mac with ArtemisKeyTests/ by Scripts/key-tests.sh.
//

import Foundation

/// The sticky modifier keys of the key row, with their Windows virtual-key codes.
enum Modifier: String, CaseIterable, Identifiable {
    case ctrl, alt, win, shift

    var id: String { rawValue }

    var keyCode: UInt16 {
        switch self {
        case .ctrl: 0xA2 // VK_LCONTROL
        case .alt: 0xA4 // VK_LMENU
        case .win: 0x5B // VK_LWIN
        case .shift: 0xA0 // VK_LSHIFT
        }
    }

    /// Moonlight's modifier flags (Limelight.h MODIFIER_*).
    var flag: UInt8 {
        switch self {
        case .ctrl: 0x02
        case .alt: 0x04
        case .win: 0x08
        case .shift: 0x01
        }
    }

    var title: String {
        switch self {
        case .ctrl: "Ctrl"
        case .alt: "Alt"
        case .win: "Win"
        case .shift: "Shift"
        }
    }

    /// The order modifiers go down in (and come up in reverse).
    static let pressOrder: [Modifier] = [.ctrl, .shift, .alt, .win]

    /// The modifier a key is, left or right (VK_LSHIFT…VK_RMENU, VK_LWIN, VK_RWIN).
    init?(keyCode: UInt16) {
        switch keyCode & 0xFF {
        case 0xA2, 0xA3, 0x11: self = .ctrl
        case 0xA4, 0xA5, 0x12: self = .alt
        case 0x5B, 0x5C: self = .win
        case 0xA0, 0xA1, 0x10: self = .shift
        default: return nil
        }
    }

    static func flags(_ modifiers: [Modifier]) -> UInt8 {
        modifiers.reduce(0) { $0 | $1.flag }
    }
}

/// One key going down or up on the PC, with the modifier flags down at that moment.
/// `nonNormalized`: the code is the character's key on a US layout, not a physical key
/// (typed text; SS_KBE_FLAG_NON_NORMALIZED).
struct HostKeyEvent: Equatable, CustomStringConvertible {
    var keyCode: UInt16
    var down: Bool
    var modifiers: UInt8
    var nonNormalized = false

    var description: String {
        let held = Modifier.pressOrder.filter { modifiers & $0.flag != 0 }.map { "+\($0.rawValue)" }
        return ([String(format: "%@ 0x%02X", down ? "down" : "up", keyCode)] + held).joined(separator: " ")
    }
}

/// Which keys are down on the PC, and the events that keep it that way.
struct HostKeyboard {
    /// An unassigned key (VK 0xE8): pressed before a lone Win or Alt comes up, so Windows doesn't
    /// open Start or the menu bar for it.
    static let maskKey: UInt16 = 0xE8

    private(set) var down: [UInt16] = []
    /// A key went down since this modifier did (its release then opens nothing).
    private var used: Set<UInt16> = []
    /// Modifiers put down by follow(held:), not by their own key.
    private var followed: [Modifier] = []

    /// The modifier flags of the keys down now.
    var modifiers: UInt8 {
        down.compactMap(Modifier.init(keyCode:)).reduce(0) { $0 | $1.flag }
    }

    func isDown(_ keyCode: UInt16) -> Bool { down.contains(keyCode) }

    /// A key down or up. An up goes out even when the key isn't known to be down (it may be,
    /// on the PC); a down of a key already down goes out again (a held key repeating).
    /// `quietly`: a Win or Alt coming up with nothing pressed since it went down gets the
    /// unassigned key first, so it opens nothing (Start, the menu bar).
    mutating func set(_ keyCode: UInt16, down isDown: Bool, quietly: Bool = false) -> [HostKeyEvent] {
        var events: [HostKeyEvent] = []
        if isDown {
            if !down.contains(keyCode) {
                for key in down where Modifier(keyCode: key) != nil { used.insert(key) }
                down.append(keyCode)
                used.remove(keyCode)
            }
            events.append(HostKeyEvent(keyCode: keyCode, down: true, modifiers: modifiers))
        } else {
            let modifier = Modifier(keyCode: keyCode)
            if quietly, down.contains(keyCode), !used.contains(keyCode), modifier == .win || modifier == .alt {
                events.append(HostKeyEvent(keyCode: Self.maskKey, down: true, modifiers: modifiers))
                events.append(HostKeyEvent(keyCode: Self.maskKey, down: false, modifiers: modifiers))
            }
            down.removeAll { $0 == keyCode }
            used.remove(keyCode)
            if let modifier, !down.contains(modifier.keyCode) {
                followed.removeAll { $0 == modifier }
            }
            events.append(HostKeyEvent(keyCode: keyCode, down: false, modifiers: modifiers))
        }
        return events
    }

    /// These modifiers down, the ones not down yet in press order: the events, and the ones it
    /// pressed (for releaseModifiers).
    mutating func pressModifiers(_ modifiers: UInt8) -> (events: [HostKeyEvent], pressed: [Modifier]) {
        let pressed = Modifier.pressOrder.filter { modifiers & $0.flag != 0 && self.modifiers & $0.flag == 0 }
        return (pressed.flatMap { set($0.keyCode, down: true) }, pressed)
    }

    /// The modifiers pressModifiers pressed come up, in reverse.
    mutating func releaseModifiers(_ pressed: [Modifier]) -> [HostKeyEvent] {
        pressed.reversed().flatMap { set($0.keyCode, down: false) }
    }

    /// A key pressed and released with these modifiers down around it: the ones not down yet go
    /// down first (in press order) and come up after it (in reverse); the ones already down stay.
    /// Returned in two parts, so the caller can wait between the key's press and its release.
    mutating func stroke(_ keyCode: UInt16, modifiers: UInt8, nonNormalized: Bool = false) -> (press: [HostKeyEvent], release: [HostKeyEvent]) {
        let (pressEvents, pressed) = pressModifiers(modifiers)
        let mark = { (event: HostKeyEvent) -> HostKeyEvent in var key = event; key.nonNormalized = nonNormalized; return key }
        let press = pressEvents + set(keyCode, down: true).map(mark)
        let release = set(keyCode, down: false).map(mark) + releaseModifiers(pressed)
        return (press, release)
    }

    /// A hardware key's held modifiers (UIKey.modifierFlags) before the key goes out. iOS now and
    /// then drops a modifier's own press (the first ⌥Tab of a session came as a bare Tab): one
    /// held but not down here goes down first, and comes up once a key arrives without it held
    /// (or with its own release). Modifiers down already, from the key row or their own key, stay.
    mutating func follow(held: UInt8) -> [HostKeyEvent] {
        var events: [HostKeyEvent] = []
        for modifier in followed.reversed() where held & modifier.flag == 0 && isDown(modifier.keyCode) {
            events += set(modifier.keyCode, down: false)
        }
        let still = down
        followed.removeAll { held & $0.flag == 0 || !still.contains($0.keyCode) }
        for modifier in Modifier.pressOrder where held & modifier.flag != 0 && modifiers & modifier.flag == 0 {
            events += set(modifier.keyCode, down: true)
            followed.append(modifier)
        }
        return events
    }

    /// Everything down comes up (the session ends): last pressed first.
    mutating func releaseAll() -> [HostKeyEvent] {
        var events: [HostKeyEvent] = []
        for key in down.reversed() { events += set(key, down: false) }
        return events
    }
}
