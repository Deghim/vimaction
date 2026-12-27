// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Testing

@testable import VimactionCore

@Suite struct SettingsFileTests {
    func load(_ json: String) -> LoadedSettings {
        Settings.load(Data(json.utf8))
    }

    @Test func theDefaultFileGivesTheDefaults() {
        #expect(load(Settings.defaultFile) == LoadedSettings(settings: Settings(), invalidFields: [], isUnreadable: false))
        #expect(Settings().hintAlphabet == "asdfghjkl")
    }

    @Test func readsTheThreeFields() {
        let loaded = load(#"{"shortcut": "ctrl+option+f", "alphabet": "QWERTY", "labelSize": 14}"#)
        #expect(loaded.invalidFields.isEmpty)
        #expect(loaded.settings.hintShortcut == Shortcut(keyCode: 3, modifiers: [.control, .option]))
        #expect(loaded.settings.hintAlphabet == "qwerty")
        #expect(loaded.settings.hintFontSize == 14)
    }

    @Test func aWrongFieldIsNamedAndKeepsItsDefault() {
        let loaded = load(#"{"shortcut": "shift+space", "alphabet": "aabbcc", "labelSize": 100, "color": 1}"#)
        #expect(loaded.invalidFields == ["alphabet", "color", "labelSize", "shortcut"])
        #expect(loaded.settings == Settings())
    }

    @Test func oneWrongFieldDoesNotSpoilTheOthers() {
        let loaded = load(#"{"alphabet": "abc123def", "labelSize": 20}"#)
        #expect(loaded.invalidFields == ["alphabet"])
        #expect(loaded.settings.hintFontSize == 20)
    }

    @Test func somethingThatIsNotAnObjectIsUnreadable() {
        for text in ["", "{", "[1]"] {
            #expect(load(text).isUnreadable)
            #expect(load(text).settings == Settings())
        }
    }

    @Test(arguments: ["space", "cmd+", "hyper+a", "cmd+nothing", ""])
    func rejectsShortcutsItCannotUse(text: String) {
        #expect(Shortcut(text: text) == nil)
    }
}
