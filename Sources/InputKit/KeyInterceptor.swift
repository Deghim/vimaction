// SPDX-License-Identifier: GPL-3.0-only

import CoreGraphics
import VimactionCore

/// Swallows the keyboard while a mode is active and reports each key press.
///
/// Its event tap is created once and switched off whenever `KeyCapture` does not need it.
@MainActor
public final class KeyInterceptor {
    /// How long after stopping a swallowed key may still be waiting for its release.
    private static let releaseLimit: Duration = .seconds(2)

    private var tap: EventTap?
    private var capture = KeyCapture()
    private var heldShortcut = HeldShortcut(modifiers: [], down: [])
    private var onKeyDown: (@MainActor (KeyStroke) -> Bool)?
    private var onClick: (@MainActor () -> Void)?
    private var onFailure: (@MainActor () -> Void)?
    private var expiry: Task<Void, Never>?

    /// When set, only these key codes are swallowed and reported; every other key reaches the application.
    public var swallowOnly: Set<UInt16>?

    public init() {}

    /// Creates the event tap ahead of the first use.
    @discardableResult
    public func prepare() -> Bool {
        if tap == nil {
            tap = EventTap(
                types: [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel],
                handler: { [weak self] type, event in self?.handle(type, event) ?? false },
                onFailure: { [weak self] in self?.onFailure?() }
            )
        }
        return tap?.prepare() ?? false
    }

    /// Starts capturing keys. Returns false when the event tap could not be switched on.
    /// - Parameters:
    ///   - shortcut: the modifiers of the shortcut that led here.
    ///   - onKeyDown: returns false to let a key reach the application.
    ///   - onClick: a mouse button went down or something was scrolled. Neither is ever swallowed.
    ///   - onFailure: the system turned the tap off for good.
    public func start(
        shortcut: Modifiers,
        onKeyDown: @escaping @MainActor (KeyStroke) -> Bool,
        onClick: @escaping @MainActor () -> Void,
        onFailure: @escaping @MainActor () -> Void
    ) -> Bool {
        expiry?.cancel()
        self.onKeyDown = onKeyDown
        self.onClick = onClick
        self.onFailure = onFailure
        swallowOnly = nil
        // They may be up already, so the real state is read.
        let down = Self.modifiers(from: CGEventSource.flagsState(.combinedSessionState))
        heldShortcut = HeldShortcut(modifiers: shortcut, down: down)
        capture.start()
        guard prepare(), tap?.enable() == true else {
            stop()
            return false
        }
        return true
    }

    /// Stops reporting keys. The tap stays on only until the swallowed keys are released.
    public func stop() {
        onKeyDown = nil
        onClick = nil
        onFailure = nil
        swallowOnly = nil
        capture.stop()
        disableIfUnneeded()
        guard capture.needsTap else { return }
        expiry?.cancel()
        expiry = Task { [weak self] in
            try? await Task.sleep(for: Self.releaseLimit)
            guard !Task.isCancelled else { return }
            self?.capture.expire()
            self?.disableIfUnneeded()
        }
    }

    private func disableIfUnneeded() {
        if !capture.needsTap { tap?.disable() }
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        // Replayed keys belong to the focused application, not the active mode.
        guard !SyntheticEvent.isOurs(event) else { return false }

        switch type {
        case .flagsChanged:
            // Modifiers are only watched, never swallowed.
            heldShortcut.update(down: Self.modifiers(from: event.flags))
            return false
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            onClick?()
            return false
        case .scrollWheel:
            // What is under the labels moves, inertia included.
            let fields: [CGEventField] = [
                .scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2,
                .scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2,
            ]
            if KeyCapture.isScroll(deltas: fields.map { event.getDoubleValueField($0) }) {
                onClick?()
            }
            return false
        case .keyUp:
            // A key that was already down before the mode started belongs to the application.
            let swallowed = capture.release(Self.keyCode(of: event))
            disableIfUnneeded()
            return swallowed
        case .keyDown:
            return keyDown(event)
        default:
            return false
        }
    }

    private func keyDown(_ event: CGEvent) -> Bool {
        let keyCode = Self.keyCode(of: event)
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

        // Once stopped, only repeats of keys already swallowed are still ours.
        guard capture.isCapturing else { return isRepeat && capture.holds(keyCode) }

        let modifiers = Self.modifiers(from: event.flags)
        // Shortcuts are always reported, so that they can close the layer.
        if let swallowOnly, !swallowOnly.contains(keyCode), modifiers.isDisjoint(with: [.command, .control, .option]) {
            return false
        }

        if isRepeat, !capture.holds(keyCode) {
            // Repeats of a key held since before activation, typically the activation shortcut itself.
            return true
        }

        capture.swallow(keyCode)
        // A key without a modifier also shows that it was let go.
        heldShortcut.update(down: modifiers)
        let stroke = KeyStroke(keyCode: keyCode, modifiers: heldShortcut.counted(modifiers), isRepeat: isRepeat, pressed: modifiers)
        let swallow = onKeyDown?(stroke) ?? true
        if !swallow {
            _ = capture.release(keyCode)
            disableIfUnneeded()
        }
        return swallow
    }

    private static func keyCode(of event: CGEvent) -> UInt16 {
        UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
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
