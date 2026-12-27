// SPDX-License-Identifier: GPL-3.0-only

/// Which keys the keyboard capture holds, and therefore whether its event tap has to be on.
public struct KeyCapture: Sendable {
    public private(set) var isCapturing = false
    /// Keys whose key-down was swallowed and whose key-up is still to come.
    private var held: Set<UInt16> = []

    public init() {}

    /// The tap is needed while capturing and until every swallowed key is released, so the
    /// application never sees a key-up without its key-down.
    public var needsTap: Bool { isCapturing || !held.isEmpty }

    public mutating func start() {
        isCapturing = true
        held = []
    }

    public mutating func stop() {
        isCapturing = false
    }

    public mutating func swallow(_ key: UInt16) {
        held.insert(key)
    }

    public func holds(_ key: UInt16) -> Bool {
        held.contains(key)
    }

    /// Returns true when the key had been swallowed, so its release is swallowed too.
    public mutating func release(_ key: UInt16) -> Bool {
        held.remove(key) != nil
    }

    /// Stops waiting for releases that never came, as after sleep.
    public mutating func expire() {
        if !isCapturing { held = [] }
    }

    /// Whether a scroll event moves anything. Events with nothing in them are sent too.
    public static func isScroll(deltas: [Double]) -> Bool {
        deltas.contains { $0 != 0 }
    }
}
