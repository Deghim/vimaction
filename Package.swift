// swift-tools-version: 6.0
// SPDX-License-Identifier: GPL-3.0-only

import PackageDescription

let package = Package(
    name: "vimaction",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "vimaction", targets: ["VimactionApp"])
    ],
    targets: [
        // Pure logic. Depends on Foundation only so it can be tested without any permission.
        .target(name: "VimactionCore"),
        // Accessibility (AXUIElement) access.
        .target(name: "AXKit", dependencies: ["VimactionCore"]),
        // Event taps, hot keys and synthesized mouse and key events.
        .target(name: "InputKit", dependencies: ["VimactionCore"]),
        // Transparent per-screen panels that draw hints.
        .target(name: "OverlayKit", dependencies: ["VimactionCore"]),
        // On-device recognition of text that the accessibility tree does not expose.
        .target(name: "ScreenVision"),
        .executableTarget(
            name: "VimactionApp",
            dependencies: ["VimactionCore", "AXKit", "InputKit", "OverlayKit", "ScreenVision"]
        ),
        .testTarget(name: "VimactionCoreTests", dependencies: ["VimactionCore"]),
    ],
    swiftLanguageModes: [.v6]
)
