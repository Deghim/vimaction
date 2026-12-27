// SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// What the app can be told to do differently. The config file sets the first three.
public struct Settings: Equatable, Sendable {
    public var hintShortcut = Shortcut(keyCode: KeyCode.space, modifiers: [.command, .shift])
    public var hintAlphabet = HintLabelGenerator.defaultAlphabet
    public var hintFontSize = 11.0
    public var hintCornerRadius = 5.0
    /// Label every visible window on every display, not only the focused one.
    public var hintAllWindows = true
    /// Label the icons in the Dock.
    public var hintDock = true
    /// Give an element the label it had the last time it was clicked.
    public var stableLabels = true

    public init() {}

    /// What a new config file holds: the defaults.
    public static var defaultFile: String {
        """
        {
          "shortcut": "shift+cmd+space",
          "alphabet": "\(HintLabelGenerator.defaultAlphabet)",
          "labelSize": 11
        }

        """
    }

    /// Reads a config file. A field that is missing keeps its default; one that is wrong
    /// or unknown is named in `invalidFields` and keeps its default too.
    public static func load(_ data: Data) -> LoadedSettings {
        guard let fields = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return LoadedSettings(settings: Settings(), invalidFields: [], isUnreadable: true)
        }
        var settings = Settings()
        var invalid: [String] = []
        for (name, value) in fields {
            switch name {
            case "shortcut":
                if let text = value as? String, let shortcut = Shortcut(text: text) {
                    settings.hintShortcut = shortcut
                } else {
                    invalid.append(name)
                }
            case "alphabet":
                let text = (value as? String)?.lowercased() ?? ""
                if HintLabelGenerator.isValid(alphabet: text), text.allSatisfy({ $0.isASCII && $0.isLetter }) {
                    settings.hintAlphabet = text
                } else {
                    invalid.append(name)
                }
            case "labelSize":
                if let size = value as? Double, (8...32).contains(size) {
                    settings.hintFontSize = size
                } else {
                    invalid.append(name)
                }
            default:
                invalid.append(name)
            }
        }
        return LoadedSettings(settings: settings, invalidFields: invalid.sorted(), isUnreadable: false)
    }
}

/// The settings read from a config file and what was wrong with it.
public struct LoadedSettings: Equatable, Sendable {
    public let settings: Settings
    public let invalidFields: [String]
    /// The file is not a JSON object, so every setting has its default.
    public let isUnreadable: Bool

    public init(settings: Settings, invalidFields: [String], isUnreadable: Bool) {
        self.settings = settings
        self.invalidFields = invalidFields
        self.isUnreadable = isUnreadable
    }
}
