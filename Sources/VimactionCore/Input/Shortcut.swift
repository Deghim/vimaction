// SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// A global keyboard shortcut: one key plus modifiers.
public struct Shortcut: Codable, Hashable, Sendable {
    public var keyCode: UInt16
    public var modifiers: Modifiers

    public init(keyCode: UInt16, modifiers: Modifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Reads a shortcut written as in the config file, such as "shift+cmd+space".
    /// Nil when it is not understood or would swallow ordinary typing.
    public init?(text: String) {
        var parts = text.lowercased()
            .split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard let key = parts.popLast(), let code = KeyCode.code(named: key) else { return nil }
        var modifiers: Modifiers = []
        for part in parts {
            switch part {
            case "cmd", "command": modifiers.insert(.command)
            case "shift": modifiers.insert(.shift)
            case "option", "alt": modifiers.insert(.option)
            case "ctrl", "control": modifiers.insert(.control)
            default: return nil
            }
        }
        self.init(keyCode: code, modifiers: modifiers)
        guard isUsable else { return nil }
    }

    /// A shortcut without Command, Control or Option would swallow ordinary typing.
    public var isUsable: Bool {
        !modifiers.isDisjoint(with: [.command, .control, .option])
    }

    public func matches(_ stroke: KeyStroke) -> Bool {
        stroke.keyCode == keyCode && stroke.modifiers == modifiers
    }

    /// The modifier symbols followed by the key name, one entry per key.
    public var displayParts: [String] {
        var parts: [String] = []
        if modifiers.contains(.control) { parts.append("⌃") }
        if modifiers.contains(.option) { parts.append("⌥") }
        if modifiers.contains(.shift) { parts.append("⇧") }
        if modifiers.contains(.command) { parts.append("⌘") }
        return parts + [KeyCode.name(of: keyCode)]
    }

    /// For example "⇧⌘Space".
    public var displayString: String {
        displayParts.joined()
    }
}

extension KeyCode {
    /// The key code of "space", "return", "tab" or of the character printed on a key.
    static func code(named name: String) -> UInt16? {
        let special = ["space": space, "return": `return`, "tab": tab]
        return special[name] ?? characters.first { String($0.value) == name }?.key
    }

    private static let names: [UInt16: String] = [
        KeyCode.return: "Return", KeyCode.tab: "Tab", KeyCode.space: "Space",
        KeyCode.delete: "Delete", KeyCode.escape: "Esc",
        KeyCode.leftArrow: "←", KeyCode.rightArrow: "→", KeyCode.downArrow: "↓", KeyCode.upArrow: "↑",
    ]

    /// A short human-readable name for a key.
    public static func name(of keyCode: UInt16) -> String {
        if let name = names[keyCode] { return name }
        if let character = characters[keyCode] { return character.uppercased() }
        return "Key \(keyCode)"
    }
}
