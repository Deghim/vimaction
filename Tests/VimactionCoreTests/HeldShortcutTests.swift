// SPDX-License-Identifier: GPL-3.0-only

import Testing

@testable import VimactionCore

@Suite struct HeldShortcutTests {
    let shortcut: Modifiers = [.command, .shift]
    let s: UInt16 = 1

    @Test func heldFromTheStartTheyDoNotCount() {
        let held = HeldShortcut(modifiers: shortcut, down: shortcut)
        #expect(held.counted(shortcut) == [])
        var session = HintSession(labels: ["S"])
        #expect(session.handle(KeyStroke(keyCode: s, modifiers: held.counted(shortcut))) == .matched(index: 0, action: .left))
        var overview = MissionControlSession(labels: ["S"])
        #expect(overview.handle(KeyStroke(keyCode: s, modifiers: held.counted(shortcut))) == .matched(index: 0))
    }

    @Test func releasedAndPressedAgainTheyCount() {
        var held = HeldShortcut(modifiers: shortcut, down: shortcut)
        held.update(down: [])
        #expect(held.counted(.shift) == .shift)
        #expect(held.counted(.command) == .command)
        #expect(held.counted(shortcut) == shortcut)
    }

    @Test func partlyReleasedOnlyTheReleasedOneCounts() {
        var held = HeldShortcut(modifiers: shortcut, down: shortcut)
        held.update(down: .command)
        #expect(held.counted(.command) == [])
        #expect(held.counted(shortcut) == .shift)
    }

    @Test func alreadyUpAtActivationTheyCount() {
        let held = HeldShortcut(modifiers: shortcut, down: [])
        #expect(held.counted(shortcut) == shortcut)
    }

    @Test func modifiersOutsideTheShortcutAlwaysCount() {
        let held = HeldShortcut(modifiers: shortcut, down: [.command, .shift, .control])
        #expect(held.counted([.command, .shift, .control]) == .control)
    }

    @Test func theShortcutIsStillRecognisedWhileHeld() {
        let stroke = KeyStroke(keyCode: KeyCode.space, modifiers: [], pressed: shortcut)
        #expect(Shortcut(keyCode: KeyCode.space, modifiers: shortcut).matches(stroke))
    }
}
