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

/// Draws labels on a transparent panel per screen. The panels and the label pictures are made
/// ahead of time and reused.
///
/// Everything passed in uses accessibility coordinates: origin at the top-left of the primary
/// screen, y growing downward.
@MainActor
public final class OverlayController {
    /// The most label pictures kept. Beyond it they are all drawn again when needed.
    private static let pictureLimit = 1000
    /// Room around a label's picture so that its border is not cut.
    private static let margin: CGFloat = 1

    private struct Picture {
        let image: CGImage
        /// The size of the label, without the margin.
        let size: CGSize
    }

    private struct Entry {
        let label: String
        let layer: CALayer
        let scale: CGFloat
    }

    private struct Placement {
        let host: CALayer
        let origin: CGPoint
        let scale: CGFloat
    }

    public var style = HintStyle() {
        didSet { pictures = [:] }
    }
    private var panels: [OverlayPanel] = []
    private var screenFrames: [CGRect] = []
    private var screenScales: [CGFloat] = []
    private var primaryHeight: CGFloat = 0
    private var entries: [Entry] = []
    private var pictures: [String: Picture] = [:]
    private var isReversed = false

    public init() {}

    /// Makes the panels and the pictures of `labels`, so that the first labels cost no more
    /// than any later ones. Call it again when the displays change.
    public func prepare(labels: [String]) {
        hide()
        panels = []
        buildPanels()
        for scale in Set(screenScales) {
            for label in labels {
                _ = picture(label, typedCount: 0, scale: scale)
            }
        }
        // The first time a panel is ordered in is far slower than the rest.
        panels.forEach {
            $0.orderFrontRegardless()
            $0.orderOut(nil)
        }
    }

    /// - Parameter committed: called once the labels have been handed to the window server.
    public func showHints(_ items: [HintItem], committed: @escaping @Sendable () -> Void = {}) {
        if panels.isEmpty { buildPanels() }
        // The pointer cannot be hidden from a background application, so a label it would
        // cover steps aside instead.
        let mouse = NSEvent.mouseLocation
        let pointerTip = CGPoint(x: mouse.x, y: primaryHeight - mouse.y)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock(committed)
        clearLayers()
        for item in items {
            addEntry(label: item.label, at: item.point, pointerTip: pointerTip)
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
            entry.layer.isHidden = !matches
            if matches {
                entry.layer.contents = picture(entry.label, typedCount: prefix.count, scale: entry.scale)?.image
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
            entry.layer.zPosition = CGFloat(isReversed ? entries.count - index : index)
        }
        CATransaction.commit()
    }

    public func hide() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        clearLayers()
        CATransaction.commit()
        panels.forEach { $0.orderOut(nil) }
    }

    // MARK: Panels

    private func buildPanels() {
        let screens = NSScreen.screens
        screenFrames = screens.map(\.frame)
        screenScales = screens.map(\.backingScaleFactor)
        // The primary screen defines the origin of both coordinate spaces.
        primaryHeight = screenFrames.first?.height ?? 0
        panels = screenFrames.map { OverlayPanel(screenFrame: $0) }
    }

    private func clearLayers() {
        entries.forEach { $0.layer.removeFromSuperlayer() }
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

    /// The label drawn once: its background, border and letters.
    private func picture(_ label: String, typedCount: Int, scale: CGFloat) -> Picture? {
        let key = "\(label) \(typedCount) \(scale)"
        if let picture = pictures[key] { return picture }

        let string = attributedLabel(label, typedCount: typedCount)
        let textSize = string.size()
        let size = CGSize(width: ceil(textSize.width) + 8, height: ceil(textSize.height) + 3)
        let margin = Self.margin
        guard
            let context = CGContext(
                data: nil, width: Int((size.width + 2 * margin) * scale), height: Int((size.height + 2 * margin) * scale),
                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: margin, y: margin)

        let bounds = CGRect(origin: .zero, size: size)
        // Never rounder than a pill.
        let radius = min(style.cornerRadius, size.height / 2)
        context.setFillColor(style.background(for: label).cgColor)
        context.addPath(CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.fillPath()
        context.setStrokeColor(NSColor(calibratedWhite: 1, alpha: 0.35).cgColor)
        context.setLineWidth(0.5)
        let inner = max(radius - 0.25, 0)
        context.addPath(CGPath(roundedRect: bounds.insetBy(dx: 0.25, dy: 0.25), cornerWidth: inner, cornerHeight: inner, transform: nil))
        context.strokePath()

        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        string.draw(at: CGPoint(x: (size.width - textSize.width) / 2, y: 1.5))
        NSGraphicsContext.current = previous

        guard let image = context.makeImage() else { return nil }
        if pictures.count >= Self.pictureLimit { pictures = [:] }
        let picture = Picture(image: image, size: size)
        pictures[key] = picture
        return picture
    }

    private func addEntry(label: String, at point: CGPoint, pointerTip: CGPoint) {
        // The size of a label does not depend on the screen, so the first scale will do to place it.
        guard let measured = picture(label, typedCount: 0, scale: screenScales.first ?? 2) else { return }
        let size = measured.size
        let point = ScreenGeometry.labelCenter(point, size: size, avoidingPointerAt: pointerTip)
        guard let placement = place(point), let picture = picture(label, typedCount: 0, scale: placement.scale) else { return }

        let margin = Self.margin
        let layer = CALayer()
        layer.frame = CGRect(
            x: (placement.origin.x - size.width / 2).rounded() - margin,
            y: (placement.origin.y - size.height / 2).rounded() - margin,
            width: size.width + 2 * margin,
            height: size.height + 2 * margin
        )
        layer.contents = picture.image
        layer.contentsScale = placement.scale
        layer.zPosition = CGFloat(entries.count)
        // A soft drop shadow that lifts the label off whatever is behind it. With its path
        // given, it is not worked out from the picture's pixels on every frame.
        let radius = min(style.cornerRadius, size.height / 2)
        layer.shadowColor = NSColor.black.cgColor
        layer.shadowOpacity = 0.28
        layer.shadowRadius = 2.5
        layer.shadowOffset = CGSize(width: 0, height: -1)
        layer.shadowPath = CGPath(
            roundedRect: CGRect(x: margin, y: margin, width: size.width, height: size.height),
            cornerWidth: radius, cornerHeight: radius, transform: nil)

        placement.host.addSublayer(layer)
        entries.append(Entry(label: label, layer: layer, scale: placement.scale))
    }
}
