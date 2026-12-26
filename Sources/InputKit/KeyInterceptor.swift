// SPDX-License-Identifier: GPL-3.0-only

import CoreGraphics
import VimactionCore

/// Swallows the keyboard while a mode is active and reports each key press.
@MainActor
public final class KeyInterceptor {
    private var tap: EventTap?
    private var onKeyDown: (@MainActor (KeyStroke) -> Bool)?
    private var onFailure: (@MainActor () -> Void)?
    private var heldShortcut = HeldShortcut(modifiers: [], down: [])
    /// Keys whose key-down was swallowed and whose key-up is still to come.
    private var heldKeys = Set<UInt16>()
    private var isDraining = false

    /// When set, only these key codes are swallowed and reported; every other key reaches the application.
    public var swallowOnly: Set<UInt16>?

    public init() {}

    /// Starts capturing keys. `onKeyDown` returns false to let a key reach the application.
    /// `onFailure` is called when the system turns the tap off for good.
    /// - Parameter shortcut: the modifiers of the shortcut that led here.
    /// Returns false when the event tap could not be installed.
    @discardableResult
    public func start(
        shortcut: Modifiers,
        onKeyDown: @escaping @MainActor (KeyStroke) -> Bool,
        onFailure: @escaping @MainActor () -> Void
    ) -> Bool {
        self.onKeyDown = onKeyDown
        self.onFailure = onFailure
        // They may be up already, so the real state is read.
        let down = Self.modifiers(from: CGEventSource.flagsState(.combinedSessionState))
        heldShortcut = HeldShortcut(modifiers: shortcut, down: down)
        isDraining = false
        swallowOnly = nil
        if tap == nil {
            tap = EventTap(
                types: [.keyDown, .keyUp, .flagsChanged],
                handler: { [weak self] type, event in self?.handle(type, event) ?? false },
                onFailure: { [weak self] in self?.onFailure?() }
            )
        }
        return tap?.start() ?? false
    }

    /// Stops reporting keys. The tap stays until every swallowed key has been released,
    /// so the target application never sees a key-up without its key-down.
    public func stop() {
        onKeyDown = nil
        onFailure = nil
        swallowOnly = nil
        if heldKeys.isEmpty {
            tap?.stop()
        } else {
            isDraining = true
        }
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        // Replayed keys belong to the focused application, not the active mode.
        guard !SyntheticEvent.isOurs(event) else { return false }
        // Modifiers are only watched, never swallowed.
        if type == .flagsChanged {
            heldShortcut.update(down: Self.modifiers(from: event.flags))
            return false
        }
        let keyCode = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))

        if type == .keyUp {
            // A key that was already down before the mode started belongs to the application.
            guard heldKeys.remove(keyCode) != nil else { return false }
            if isDraining, heldKeys.isEmpty {
                isDraining = false
                tap?.stop()
            }
            return true
        }

        guard type == .keyDown else { return false }
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

        if isDraining {
            // Only repeats of keys we already swallowed are still ours.
            return isRepeat && heldKeys.contains(keyCode)
        }

        let modifiers = Self.modifiers(from: event.flags)
        // Shortcuts are always reported, so that they can close the layer.
        if let swallowOnly, !swallowOnly.contains(keyCode), modifiers.isDisjoint(with: [.command, .control, .option]) {
            return false
        }

        if isRepeat, !heldKeys.contains(keyCode) {
            // Repeats of a key held since before activation, typically the activation shortcut itself.
            return true
        }

        heldKeys.insert(keyCode)
        // A key without a modifier also shows that it was let go.
        heldShortcut.update(down: modifiers)
        let stroke = KeyStroke(keyCode: keyCode, modifiers: heldShortcut.counted(modifiers), isRepeat: isRepeat, pressed: modifiers)
        let swallow = onKeyDown?(stroke) ?? true
        if !swallow {
            heldKeys.remove(keyCode)
            if isDraining, heldKeys.isEmpty {
                isDraining = false
                tap?.stop()
            }
        }
        return swallow
    }

    private static func modifiers(from flags: CGEventFlags) -> Modifiers {
        var modifiers: Modifiers = []
        if flags.contains(.maskShift) { modifiers.insert(.shift) }
        if flags.contains(.maskControl) { modifiers.insert(.control) }
        if flags.contains(.maskAlternate) { modifiers.insert(.option) }
        if flags.contains(.maskCommand) { modifiers.insert(.command) }
        return modifiers
    }
}
