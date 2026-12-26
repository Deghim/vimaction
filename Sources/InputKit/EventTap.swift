// SPDX-License-Identifier: GPL-3.0-only

import CoreGraphics
import Foundation

/// A session-level event tap on the main run loop that can swallow events.
@MainActor
public final class EventTap {
    /// Returns true to swallow the event.
    public typealias Handler = @MainActor (CGEventType, CGEvent) -> Bool

    private let mask: CGEventMask
    private let handler: Handler
    private let onFailure: @MainActor () -> Void
    private var port: CFMachPort?
    private var isEnabled = false

    public init(types: [CGEventType], handler: @escaping Handler, onFailure: @escaping @MainActor () -> Void) {
        mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
        self.handler = handler
        self.onFailure = onFailure
    }

    /// Creates the tap, switched off, so that switching it on later costs next to nothing.
    /// Returns false when the system refuses, which happens without the Accessibility permission.
    @discardableResult
    public func prepare() -> Bool {
        guard port == nil else { return true }

        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let tap = Unmanaged<EventTap>.fromOpaque(refcon).takeUnretainedValue()
            // The run loop source is on the main run loop, so this runs on the main thread.
            let swallow = MainActor.assumeIsolated { tap.receive(type, event) }
            return swallow ? nil : Unmanaged.passUnretained(event)
        }

        guard
            let port = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: callback,
                userInfo: Unmanaged.passUnretained(self).toOpaque()
            )
        else { return false }

        CGEvent.tapEnable(tap: port, enable: false)
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0), .commonModes)
        self.port = port
        return true
    }

    /// Switches the tap on. Returns false when it cannot be.
    public func enable() -> Bool {
        guard prepare(), let port else { return false }
        isEnabled = true
        CGEvent.tapEnable(tap: port, enable: true)
        return CGEvent.tapIsEnabled(tap: port)
    }

    public func disable() {
        isEnabled = false
        if let port {
            CGEvent.tapEnable(tap: port, enable: false)
        }
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) -> Bool {
        // The system disables a tap whose callback was too slow; without this every key would leak through.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // A tap switched off on purpose stays off.
            if isEnabled, let port {
                CGEvent.tapEnable(tap: port, enable: true)
                if !CGEvent.tapIsEnabled(tap: port) { onFailure() }
            }
            return false
        }
        return handler(type, event)
    }
}
