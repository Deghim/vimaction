// SPDX-License-Identifier: GPL-3.0-only
/// What a completed hint does to its element.
public enum ClickAction: Equatable, Sendable {
    case left
    case right
    case double
    /// A left click with the Command flag, which opens links in a new tab.
    case commandLeft

    /// The action selected by the modifiers held on the final label key.
    public init(modifiers: Modifiers) {
        if modifiers.contains(.shift) {
            self = .right
        } else if modifiers.contains(.command) {
            self = .double
        } else if modifiers.contains(.control) {
            self = .commandLeft
        } else {
            self = .left
        }
    }
}

public enum HintEvent: Equatable, Sendable {
    /// The typed prefix changed. `visible` holds the indices of labels that still match.
    case updated(prefix: String, visible: [Int])
    /// The key would leave no matching label. The prefix is unchanged.
    case rejected
    /// Cycle the stacking order of overlapping labels.
    case rotate
    case matched(index: Int, action: ClickAction)
    case exit
    /// A shortcut that is not a label action: the layer closes and the key reaches the application.
    case passThrough
    case ignored
}

/// The input state machine of label click mode.
public struct HintSession: Sendable {
    public private(set) var labels: [String]
    public private(set) var prefix = ""

    /// `labels` must be uppercase and prefix-free, as produced by `HintLabelGenerator`.
    public init(labels: [String]) {
        self.labels = labels
    }

    /// Adds labels for elements found after the first ones were shown. Together with the
    /// existing labels they must still be prefix-free.
    public mutating func append(labels more: [String]) {
        labels.append(contentsOf: more)
    }

    public var visible: [Int] {
        labels.indices.filter { labels[$0].hasPrefix(prefix) }
    }

    public mutating func handle(_ stroke: KeyStroke) -> HintEvent {
        if stroke.keyCode == KeyCode.escape
            || (stroke.keyCode == KeyCode.leftBracket && stroke.modifiers.contains(.control))
        {
            return .exit
        }
        // Auto-repeat would otherwise type a label character many times.
        if stroke.isRepeat { return .ignored }

        let isShortcut = !stroke.modifiers.isDisjoint(with: [.command, .control, .option])
        if !isShortcut {
            switch stroke.keyCode {
            case KeyCode.delete:
                guard !prefix.isEmpty else { return .ignored }
                prefix.removeLast()
                return .updated(prefix: prefix, visible: visible)
            case KeyCode.space:
                return .rotate
            default:
                break
            }
        }

        // Only Command alone or Control alone, on a letter that narrows the labels, is a label action.
        let isAction = !isShortcut || stroke.modifiers == .command || stroke.modifiers == .control
        guard isAction, let character = stroke.character, character.isLetter else {
            return isShortcut ? .passThrough : .ignored
        }
        let candidate = prefix + character.uppercased()
        let matching = labels.indices.filter { labels[$0].hasPrefix(candidate) }
        guard !matching.isEmpty else { return isShortcut ? .passThrough : .rejected }

        if let index = matching.first(where: { labels[$0] == candidate }) {
            return .matched(index: index, action: ClickAction(modifiers: stroke.modifiers))
        }
        prefix = candidate
        return .updated(prefix: prefix, visible: matching)
    }
}
