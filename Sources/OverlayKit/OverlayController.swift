// SPDX-License-Identifier: GPL-3.0-only

import AppKit
import VimactionCore

/// One label to draw. `point` is in accessibility coordinates.
public struct HintItem: Sendable {
    public let label: String
    public let point: CGPoint

    public init(label: String, point: CGPoint) {
        self.label = label
        self.point = point
    }
}

public struct HintStyle: Sendable {
    public var fontSize: CGFloat = 11
    public var cornerRadius: CGFloat = 5

    public init() {}

    /// Bright colours, chosen to stay readable under white text.
    private static let palette: [NSColor] = [
        NSColor(srgbRed: 0.23, green: 0.51, blue: 0.96, alpha: 1),  // blue
        NSColor(srgbRed: 0.55, green: 0.36, blue: 0.96, alpha: 1),  // violet
        NSColor(srgbRed: 0.93, green: 0.28, blue: 0.60, alpha: 1),  // pink
        NSColor(srgbRed: 0.96, green: 0.45, blue: 0.09, alpha: 1),  // orange
        NSColor(srgbRed: 0.06, green: 0.65, blue: 0.47, alpha: 1),  // green
        NSColor(srgbRed: 0.03, green: 0.60, blue: 0.75, alpha: 1),  // teal
    ]

    /// The colour follows the label's first letter, so labels that start alike, and are
    /// narrowed down together, look alike.
    func background(for label: String) -> NSColor {
        let seed = Int(label.unicodeScalars.first?.value ?? 0)
        return Self.palette[seed % Self.palette.count]
    }
}

/// Draws labels on a transparent panel per screen.
///
/// Everything passed in uses accessibility coordinates: origin at the top-left of the primary
/// screen, y growing downward.
@MainActor
public final class OverlayController {
    private struct Entry {
        let label: String
        let background: CALayer
        let text: CATextLayer
    }

    private struct Placement {
        let host: CALayer
        let origin: CGPoint
        let scale: CGFloat
    }

    public var style = HintStyle()
    private var panels: [OverlayPanel] = []
    private var screenFrames: [CGRect] = []
    private var screenScales: [CGFloat] = []
    private var primaryHeight: CGFloat = 0
    private var entries: [Entry] = []
    private var isReversed = false
    /// Where the pointer's tip was when the panels were prepared, in accessibility coordinates.
    private var pointerTip: CGPoint?

    public init() {}

    public func showHints(_ items: [HintItem]) {
        preparePanels()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        clearLayers()
        for item in items {
            addEntry(label: item.label, at: item.point)
        }
        CATransaction.commit()
        panels.forEach { $0.orderFrontRegardless() }
    }

    /// Adds labels to the ones already shown, for elements that were found later.
    /// `typedPrefix` is what the user has typed so far; labels that do not start with it stay hidden.
    public func appendHints(_ items: [HintItem], typedPrefix: String) {
        preparePanels()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for item in items {
            let countBefore = entries.count
            addEntry(label: item.label, at: item.point)
            if entries.count > countBefore, !item.label.hasPrefix(typedPrefix) {
                entries[countBefore].background.isHidden = true
            }
        }
        CATransaction.commit()
        panels.forEach { $0.orderFrontRegardless() }
    }

    /// Dims the typed prefix and hides labels that no longer match.
    public func update(prefix: String) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for entry in entries {
            let matches = entry.label.hasPrefix(prefix)
            entry.background.isHidden = !matches
            if matches {
                entry.text.string = attributedLabel(entry.label, typedCount: prefix.count)
            }
        }
        CATransaction.commit()
    }

    /// Flips the stacking order so labels hidden under others come to the front.
    public func rotate() {
        isReversed.toggle()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, entry) in entries.enumerated() {
            entry.background.zPosition = CGFloat(isReversed ? entries.count - index : index)
        }
        CATransaction.commit()
    }

    public func hide() {
        clearLayers()
        panels.forEach { $0.orderOut(nil) }
        panels.removeAll()
    }

    // MARK: Panels

    /// Creates one panel per screen unless they exist already.
    private func preparePanels() {
        guard panels.isEmpty else { return }
        let screens = NSScreen.screens
        screenFrames = screens.map(\.frame)
        screenScales = screens.map(\.backingScaleFactor)
        // The primary screen defines the origin of both coordinate spaces.
        primaryHeight = screenFrames.first?.height ?? 0
        let mouse = NSEvent.mouseLocation
        pointerTip = CGPoint(x: mouse.x, y: primaryHeight - mouse.y)
        panels = screenFrames.map { OverlayPanel(screenFrame: $0) }
    }

    private func clearLayers() {
        entries.forEach { $0.background.removeFromSuperlayer() }
        entries.removeAll()
        isReversed = false
    }

    /// Finds the panel that shows `point` and converts it into that panel's layer coordinates.
    private func place(_ point: CGPoint) -> Placement? {
        let global = ScreenGeometry.flipped(CGRect(origin: point, size: .zero), primaryScreenHeight: primaryHeight)
        // A point has no area, so it is probed with a small square.
        let probe = global.insetBy(dx: -0.5, dy: -0.5)
        guard let index = ScreenGeometry.indexOfScreen(containing: probe, screenFrames: screenFrames),
            let host = panels[index].contentView?.layer
        else { return nil }
        return Placement(
            host: host,
            origin: CGPoint(x: global.minX - screenFrames[index].minX, y: global.minY - screenFrames[index].minY),
            scale: screenScales[index]
        )
    }

    // MARK: Layers

    private func attributedLabel(_ label: String, typedCount: Int) -> NSAttributedString {
        let color = NSColor.white
        let string = NSMutableAttributedString(
            string: label,
            attributes: [
                .font: NSFont.systemFont(ofSize: style.fontSize, weight: .bold),
                .foregroundColor: color,
            ]
        )
        if typedCount > 0 {
            string.addAttribute(
                .foregroundColor,
                value: color.withAlphaComponent(0.4),
                range: NSRange(location: 0, length: min(typedCount, label.count))
            )
        }
        return string
    }

    private func addEntry(label: String, at point: CGPoint) {
        let string = attributedLabel(label, typedCount: 0)
        let textSize = string.size()
        let size = CGSize(width: ceil(textSize.width) + 8, height: ceil(textSize.height) + 3)
        // The pointer cannot be hidden from a background application, so a label it would
        // cover steps aside instead.
        let point = ScreenGeometry.labelCenter(point, size: size, avoidingPointerAt: pointerTip)
        guard let placement = place(point) else { return }

        let background = CALayer()
        background.frame = CGRect(
            x: (placement.origin.x - size.width / 2).rounded(),
            y: (placement.origin.y - size.height / 2).rounded(),
            width: size.width,
            height: size.height
        )
        background.backgroundColor = style.background(for: label).cgColor
        background.borderColor = NSColor(calibratedWhite: 1, alpha: 0.35).cgColor
        background.borderWidth = 0.5
        // Never rounder than a pill.
        background.cornerRadius = min(style.cornerRadius, size.height / 2)
        background.zPosition = CGFloat(entries.count)
        // A soft drop shadow that lifts the label off whatever is behind it.
        background.shadowColor = NSColor.black.cgColor
        background.shadowOpacity = 0.28
        background.shadowRadius = 2.5
        background.shadowOffset = CGSize(width: 0, height: -1)

        let text = CATextLayer()
        text.string = string
        text.contentsScale = placement.scale
        text.alignmentMode = .center
        text.frame = CGRect(x: 0, y: 1.5, width: size.width, height: ceil(textSize.height))
        background.addSublayer(text)

        placement.host.addSublayer(background)
        entries.append(Entry(label: label, background: background, text: text))
    }
}
