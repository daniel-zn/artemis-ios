//
//  main.swift
//  ArtemisKeyTests
//
//  The key events the PC gets (Artemis/Desktop/HostKeyboard.swift), in order: the key row's
//  sticky modifiers, a hardware keyboard's held keys, and both together. Each case names the
//  shortcut it stands for. Run: Scripts/key-tests.sh (no Simulator).
//

import Foundation

var failures = 0
var count = 0

func check(_ name: String, _ got: [HostKeyEvent], _ expected: [String]) {
    count += 1
    let lines = got.map(\.description)
    if lines == expected {
        print("ok    \(name)")
    } else {
        failures += 1
        print("FAIL  \(name):\n      got      \(lines)\n      expected \(expected)")
    }
}

func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String) {
    count += 1
    if condition { print("ok    \(name)") } else { failures += 1; print("FAIL  \(name): \(detail())") }
}

let ctrl = Modifier.ctrl.flag, alt = Modifier.alt.flag, win = Modifier.win.flag, shift = Modifier.shift.flag
let tab: UInt16 = 0x09, l: UInt16 = 0x4C, c: UInt16 = 0x43

// Key row, Alt latched (one tap) then Tab: Alt down, Tab down and up, Alt up (a quick switch)
do {
    var keyboard = HostKeyboard()
    let stroke = keyboard.stroke(tab, modifiers: alt)
    check("latched Alt + Tab: press", stroke.press, ["down 0xA4 +alt", "down 0x09 +alt"])
    check("latched Alt + Tab: release", stroke.release, ["up 0x09 +alt", "up 0xA4"])
    check("latched Alt + Tab: nothing left down", keyboard.down.isEmpty, "\(keyboard.down)")
}

// Key row, Alt locked (double tap) then Tab, Tab, Tab, then Alt tapped off: Alt stays down the
// whole time, so Windows' switcher stays open and moves on; it comes up only at the end
do {
    var keyboard = HostKeyboard()
    var events = keyboard.set(Modifier.alt.keyCode, down: true, quietly: true)
    for _ in 0..<3 {
        let stroke = keyboard.stroke(tab, modifiers: alt)
        events += stroke.press + stroke.release
    }
    events += keyboard.set(Modifier.alt.keyCode, down: false, quietly: true)
    check("locked Alt + Tab ×3", events, ["down 0xA4 +alt",
                                          "down 0x09 +alt", "up 0x09 +alt",
                                          "down 0x09 +alt", "up 0x09 +alt",
                                          "down 0x09 +alt", "up 0x09 +alt",
                                          "up 0xA4"])
}

// Key row, Win latched then a typed l: Win down, L down and up, Win up, in that order
do {
    var keyboard = HostKeyboard()
    let stroke = keyboard.stroke(l, modifiers: win, nonNormalized: true)
    check("latched Win + l", stroke.press + stroke.release, ["down 0x5B +win", "down 0x4C +win", "up 0x4C +win", "up 0x5B"])
    check("latched Win + l: the letter is non-normalized, Win isn't", stroke.press.map(\.nonNormalized) == [false, true]
          && stroke.release.map(\.nonNormalized) == [true, false], "\(stroke.press + stroke.release)")
}

// A locked Win or Alt tapped off with no key in between opens nothing: the unassigned key first
do {
    var keyboard = HostKeyboard()
    var events = keyboard.set(Modifier.win.keyCode, down: true, quietly: true)
    events += keyboard.set(Modifier.win.keyCode, down: false, quietly: true)
    check("locked Win, unlocked unused", events, ["down 0x5B +win", "down 0xE8 +win", "up 0xE8 +win", "up 0x5B"])
    var used = HostKeyboard()
    events = used.set(Modifier.win.keyCode, down: true, quietly: true)
    let d = used.stroke(0x44, modifiers: win)
    events += d.press + d.release + used.set(Modifier.win.keyCode, down: false, quietly: true)
    check("locked Win + D, unlocked: no mask key", events, ["down 0x5B +win", "down 0x44 +win", "up 0x44 +win", "up 0x5B"])
    var shiftOnly = HostKeyboard()
    events = shiftOnly.set(Modifier.shift.keyCode, down: true, quietly: true)
    events += shiftOnly.set(Modifier.shift.keyCode, down: false, quietly: true)
    check("locked Shift, unlocked unused: no mask key", events, ["down 0xA0 +shift", "up 0xA0"])
}

// A shortcut (Task Manager, Ctrl+Shift+Esc) with Ctrl already locked: only Shift goes down and up
// around it; Ctrl stays down
do {
    var keyboard = HostKeyboard()
    _ = keyboard.set(Modifier.ctrl.keyCode, down: true, quietly: true)
    let stroke = keyboard.stroke(0x1B, modifiers: ctrl | shift)
    check("locked Ctrl + Ctrl+Shift+Esc", stroke.press + stroke.release,
          ["down 0xA0 +ctrl +shift", "down 0x1B +ctrl +shift", "up 0x1B +ctrl +shift", "up 0xA0 +ctrl"])
    check("locked Ctrl stays down", keyboard.down == [Modifier.ctrl.keyCode], "\(keyboard.down)")
}

// Hardware keyboard: Option held, Tab pressed three times, Option let go (each key as it went)
do {
    var keyboard = HostKeyboard()
    var events = keyboard.set(0xA4, down: true)
    for _ in 0..<3 { events += keyboard.set(tab, down: true) + keyboard.set(tab, down: false) }
    events += keyboard.set(0xA4, down: false)
    check("hardware Alt held + Tab ×3", events, ["down 0xA4 +alt",
                                                 "down 0x09 +alt", "up 0x09 +alt",
                                                 "down 0x09 +alt", "up 0x09 +alt",
                                                 "down 0x09 +alt", "up 0x09 +alt",
                                                 "up 0xA4"])
}

// Hardware keyboard: ⌘ (Win) held, L: Win+L with the Win flag on L's press
do {
    var keyboard = HostKeyboard()
    let events = keyboard.set(0x5B, down: true) + keyboard.set(l, down: true) + keyboard.set(l, down: false) + keyboard.set(0x5B, down: false)
    check("hardware Win + L", events, ["down 0x5B +win", "down 0x4C +win", "up 0x4C +win", "up 0x5B"])
}

// Hardware Alt held while the key row's Tab is tapped: Alt isn't pressed again or let up
do {
    var keyboard = HostKeyboard()
    _ = keyboard.set(0xA4, down: true)
    let stroke = keyboard.stroke(tab, modifiers: 0)
    check("hardware Alt + key row Tab", stroke.press + stroke.release, ["down 0x09 +alt", "up 0x09 +alt"])
    check("hardware Alt still down", keyboard.down == [0xA4], "\(keyboard.down)")
}

// A right-hand modifier counts as that modifier (Right Alt held, Tab)
do {
    var keyboard = HostKeyboard()
    let events = keyboard.set(0xA5, down: true) + keyboard.set(tab, down: true)
    check("right Alt + Tab", events, ["down 0xA5 +alt", "down 0x09 +alt"])
    let stroke = keyboard.stroke(c, modifiers: alt)
    check("right Alt held: a stroke with Alt presses no second Alt", stroke.press, ["down 0x43 +alt"])
}

// iOS dropped Option's own press: Tab arrives with Option held, Alt goes down first and stays
// through the next Tab; it comes up with Option's release, or with a key that has it no longer held
do {
    var keyboard = HostKeyboard()
    var events = keyboard.follow(held: alt) + keyboard.set(tab, down: true) + keyboard.set(tab, down: false)
    events += keyboard.follow(held: alt) + keyboard.set(tab, down: true) + keyboard.set(tab, down: false)
    events += keyboard.set(0xA4, down: false)
    events += keyboard.follow(held: 0) + keyboard.set(c, down: true)
    check("dropped Option press, Tab ×2, Option up", events, ["down 0xA4 +alt",
                                                              "down 0x09 +alt", "up 0x09 +alt",
                                                              "down 0x09 +alt", "up 0x09 +alt",
                                                              "up 0xA4", "down 0x43"])
    var other = HostKeyboard()
    var lost = other.follow(held: win) + other.set(l, down: true) + other.set(l, down: false)
    lost += other.follow(held: 0) + other.set(c, down: true)
    check("dropped ⌘ press and release: Win up with the next key", lost, ["down 0x5B +win", "down 0x4C +win", "up 0x4C +win", "up 0x5B", "down 0x43"])
}

// iOS dropped Option's press and release: ⌘ goes down without Option held, so Alt comes up first
// (Alt+Tab, then Win+L, as the hardware keyboard pressed them)
do {
    var keyboard = HostKeyboard()
    var events = keyboard.follow(held: alt) + keyboard.set(tab, down: true) + keyboard.follow(held: alt) + keyboard.set(tab, down: false)
    events += keyboard.follow(held: 0) + keyboard.set(0x5B, down: true)
    events += keyboard.follow(held: win) + keyboard.set(l, down: true) + keyboard.follow(held: win) + keyboard.set(l, down: false)
    events += keyboard.follow(held: 0) + keyboard.set(0x5B, down: false)
    check("dropped Option press and release, then ⌘L", events, ["down 0xA4 +alt", "down 0x09 +alt", "up 0x09 +alt", "up 0xA4",
                                                                "down 0x5B +win", "down 0x4C +win", "up 0x4C +win", "up 0x5B"])
}

// Held modifiers from their own keys or the key row aren't pressed again, or let up by follow
do {
    var keyboard = HostKeyboard()
    _ = keyboard.set(0xA5, down: true)
    _ = keyboard.pressModifiers(ctrl)
    check("follow: Right Alt and locked Ctrl already down", keyboard.follow(held: alt | ctrl), [])
    check("follow: never lets up what it didn't press", keyboard.follow(held: 0), [])
    check("follow: both still down", keyboard.down == [0xA5, 0xA2], "\(keyboard.down)")
}

// The session ends with keys down: they come up, last pressed first
do {
    var keyboard = HostKeyboard()
    _ = keyboard.set(Modifier.ctrl.keyCode, down: true)
    _ = keyboard.set(Modifier.alt.keyCode, down: true, quietly: true)
    check("release all", keyboard.releaseAll(), ["up 0xA4 +ctrl", "up 0xA2"])
    check("release all: nothing down", keyboard.down.isEmpty, "\(keyboard.down)")
}

runKeyPropertyTests()

print("\(count - failures)/\(count) passed")
exit(failures == 0 ? 0 : 1)
