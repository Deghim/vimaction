// SPDX-License-Identifier: GPL-3.0-only
/// Modifier keys held during a key stroke.
public struct Modifiers: OptionSet, Hashable, Sendable, Codable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let shift = Modifiers(rawValue: 1 << 0)
    public static let control = Modifiers(rawValue: 1 << 1)
    public static let option = Modifiers(rawValue: 1 << 2)
    public static let command = Modifiers(rawValue: 1 << 3)
}

/// The modifiers of the shortcut that are still held since it was pressed. They do not count
/// until each has been let go once, so that a label typed quickly stays a plain label.
public struct HeldShortcut: Sendable {
    private var held: Modifiers

    /// - Parameters:
    ///   - modifiers: those of the shortcut.
    ///   - down: the ones that are down when the labels are activated.
    public init(modifiers: Modifiers, down: Modifiers) {
        held = modifiers.intersection(down)
    }

    /// Notes which modifiers are down now.
    public mutating func update(down: Modifiers) {
        held.formIntersection(down)
    }

    /// The modifiers of `down` that mean something to a label.
    public func counted(_ down: Modifiers) -> Modifiers {
        down.subtracting(held)
    }
}

/// A key press identified by its physical key code, independent of the active input method.
public struct KeyStroke: Hashable, Sendable {
    public let keyCode: UInt16
    /// The modifiers that count for a label.
    public let modifiers: Modifiers
    /// The modifiers that are physically down, which is what a shortcut is matched against.
    public let pressed: Modifiers
    public let isRepeat: Bool

    public init(keyCode: UInt16, modifiers: Modifiers = [], isRepeat: Bool = false, pressed: Modifiers? = nil) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.isRepeat = isRepeat
        self.pressed = pressed ?? modifiers
    }

    /// The unshifted character printed on this key of an ANSI keyboard, if it has one.
    public var character: Character? {
        KeyCode.characters[keyCode]
    }
}

/// Virtual key codes of an ANSI keyboard.
public enum KeyCode {
    public static let `return`: UInt16 = 36
    public static let tab: UInt16 = 48
    public static let space: UInt16 = 49
    public static let delete: UInt16 = 51
    public static let escape: UInt16 = 53
    public static let leftArrow: UInt16 = 123
    public static let rightArrow: UInt16 = 124
    public static let downArrow: UInt16 = 125
    public static let upArrow: UInt16 = 126
    public static let leftBracket: UInt16 = 33
    public static let j: UInt16 = 38
    public static let slash: UInt16 = 44

    static let characters: [UInt16: Character] = [
        0: "a", 1: "s", 2: "d", 3: "f", 4: "h", 5: "g", 6: "z", 7: "x", 8: "c", 9: "v",
        11: "b", 12: "q", 13: "w", 14: "e", 15: "r", 16: "y", 17: "t",
        18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7",
        27: "-", 28: "8", 29: "0", 30: "]", 31: "o", 32: "u", 33: "[", 34: "i", 35: "p",
        37: "l", 38: "j", 39: "'", 40: "k", 41: ";", 42: "\\", 43: ",", 44: "/",
        45: "n", 46: "m", 47: ".", 50: "`",
    ]
}
