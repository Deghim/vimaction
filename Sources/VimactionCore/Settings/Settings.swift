// SPDX-License-Identifier: GPL-3.0-only

/// What the app can be told to do differently. Only the defaults are used until there is a config file.
public struct Settings: Equatable, Sendable {
    public var hintAlphabet = HintLabelGenerator.defaultAlphabet
    public var hintFontSize = 11.0
    public var hintCornerRadius = 5.0
    public var hintShortcut = Shortcut(keyCode: KeyCode.space, modifiers: [.command, .shift])
    /// Label every visible window on every display, not only the focused one.
    public var hintAllWindows = true
    /// Label the icons in the Dock.
    public var hintDock = true
    /// Give an element the label it had the last time it was clicked.
    public var stableLabels = true
    /// Tell applications that an assistive app is present, which some need before they expose
    /// their interface. It can disturb window managers, so it is off unless asked for.
    public var compatibilityMode = false

    public init() {}
}
