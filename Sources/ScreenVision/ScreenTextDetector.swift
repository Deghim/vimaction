// SPDX-License-Identifier: GPL-3.0-only

import CoreGraphics
import CoreText
import Foundation
@preconcurrency import ScreenCaptureKit
import Vision
import os

/// A piece of text found in a screenshot. `frame` uses accessibility coordinates.
public struct TextRegion: Sendable, Equatable {
    public let text: String
    public let frame: CGRect
}

/// A window as the window server lists it, which answers at once.
public struct FrontWindow: Sendable, Equatable {
    public let id: CGWindowID
    public let pid: pid_t
    /// In accessibility coordinates.
    public let frame: CGRect
}

/// Finds text in a window by looking at its pixels. Everything runs on the device,
/// and the screenshot only ever exists in memory.
public enum ScreenTextDetector {
    /// The most pixels one capture may hold, which bounds the memory of a scan.
    private static let maximumPixels: CGFloat = 2560 * 1440
    private static let queue = ScanQueue()
    private static let windows = WindowCache()
    private static let log = Logger(subsystem: "io.github.deghim.vimaction", category: "latency")

    /// Spanish and English, as far as the fast level supports them on this system.
    private static let languages: [String] = {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        let supported = (try? request.supportedRecognitionLanguages()) ?? []
        return ["es-ES", "en-US"].filter(supported.contains)
    }()

    /// Whether this process may capture the screen.
    public static var hasPermission: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// Asks the system to show its Screen Recording prompt. Returns whether access is granted now.
    @discardableResult
    public static func requestPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    /// Loads the recognition model and the capture service ahead of the first real request,
    /// which would otherwise take far longer than anyone keeps hint mode open.
    public static func warmUp() async {
        if let sample = sampleImage() {
            _ = try? VNImageRequestHandler(cgImage: sample, options: [:]).perform([makeRequest()])
        }
        if hasPermission {
            await refreshWindows()
        }
    }

    /// The frontmost window of `pid` that is large enough to hold text to click.
    public static func frontWindow(pid: pid_t) -> FrontWindow? {
        onScreenWindows().first { $0.pid == pid }
    }

    /// Whether the window can be captured without listing the shareable windows first.
    public static func isListed(_ window: FrontWindow) -> Bool {
        windows[window.id].map { isSameSize($0.frame.size, window.frame.size) } ?? false
    }

    /// Lists the shareable windows again when one is new or has another size.
    public static func refreshWindowListIfStale() async {
        guard hasPermission, onScreenWindows().contains(where: { !windows.hasSeen($0) }) else { return }
        await refreshWindows()
    }

    /// Recognises the text in `window`, capturing `share` of the usual pixels. Scans run one
    /// at a time.
    public static func textRegions(of window: FrontWindow, share: Double) async throws -> [TextRegion] {
        try await queue.run { try await scan(window, share: share) }
    }

    private static func scan(_ window: FrontWindow, share: Double) async throws -> [TextRegion] {
        // A window that only moved keeps its entry: it is captured by number, at its current frame.
        if !isListed(window) {
            log.notice("textRecognition: window \(windows[window.id] == nil ? "not enumerated" : "resized", privacy: .public)")
            await refreshWindows()
        }
        try Task.checkCancellation()
        guard let shared = windows[window.id] else { return [] }
        let image = try await grayCapture(of: shared, window: window, share: share)
        return try await recognize(image, windowFrame: window.frame)
    }

    /// A grey copy of the window, which recognition needs less memory for. The colour
    /// capture is released when this returns.
    private static func grayCapture(of shared: SCWindow, window: FrontWindow, share: Double) async throws -> CGImage {
        let filter = SCContentFilter(desktopIndependentWindow: shared)
        let scale = CGFloat(filter.pointPixelScale)
        let width = window.frame.width * scale
        let height = window.frame.height * scale
        // Shrinks both sides alike when the window has more pixels than the cap.
        let shrink = min(1, (maximumPixels / max(width * height, 1)).squareRoot()) * share.squareRoot()
        let configuration = SCStreamConfiguration()
        configuration.width = Int(width * shrink)
        configuration.height = Int(height * shrink)
        configuration.showsCursor = false
        // Without this the image is padded by the window shadow and no longer maps onto the frame.
        configuration.ignoreShadowsSingleWindow = true
        // An open menu is a child window: with it the image covers more than the window's frame.
        if #available(macOS 14.2, *), hasOpenMenu(pid: window.pid) {
            configuration.includeChildWindows = false
        }

        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        try Task.checkCancellation()
        guard
            let context = CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            )
        else { return image }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage() ?? image
    }

    private static func refreshWindows() async {
        let seen = onScreenWindows()
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else { return }
        windows.replace(with: content.windows, seen: seen)
    }

    private static func isSameSize(_ a: CGSize, _ b: CGSize) -> Bool {
        abs(a.width - b.width) < 4 && abs(a.height - b.height) < 4
    }

    private static func windowList() -> [[String: Any]] {
        CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    }

    private static func hasOpenMenu(pid: pid_t) -> Bool {
        let level = Int(CGWindowLevelForKey(.popUpMenuWindow))
        return windowList().contains {
            ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid
                && ($0[kCGWindowLayer as String] as? NSNumber)?.intValue == level
        }
    }

    /// The ordinary windows on screen, front to back.
    private static func onScreenWindows() -> [FrontWindow] {
        windowList().compactMap { entry in
            guard (entry[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                let pid = (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                let number = (entry[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
                let frame = CGRect(dictionaryRepresentation: bounds),
                frame.width >= 80, frame.height >= 80
            else { return nil }
            return FrontWindow(id: number, pid: pid, frame: frame)
        }
    }

    private static func makeRequest() -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        if !languages.isEmpty { request.recognitionLanguages = languages }
        request.usesLanguageCorrection = false
        return request
    }

    /// A small image with a few words, enough to make Vision load its model.
    private static func sampleImage() -> CGImage? {
        guard
            let context = CGContext(
                data: nil, width: 320, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            )
        else { return nil }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 320, height: 64))

        let font = CTFontCreateWithName("Helvetica" as CFString, 30, nil)
        let attributes = [kCTFontAttributeName: font] as CFDictionary
        guard let text = CFAttributedStringCreate(nil, "vimaction Archivo" as CFString, attributes) else { return nil }
        context.textPosition = CGPoint(x: 12, y: 20)
        CTLineDraw(CTLineCreateWithAttributedString(text), context)
        return context.makeImage()
    }

    private static func recognize(_ image: CGImage, windowFrame: CGRect) async throws -> [TextRegion] {
        // The request is only read after `perform` returns, and `cancel` is safe to call from any thread.
        nonisolated(unsafe) let request = makeRequest()
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            // Frees Vision's temporary buffers as soon as the request is done.
            try autoreleasepool {
                try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
            }
        } onCancel: {
            // Leaving the mode stops recognition, so abandoned requests do not pile up and slow the next one.
            request.cancel()
        }
        try Task.checkCancellation()

        return (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            return TextRegion(
                text: candidate.string,
                frame: frame(of: observation.boundingBox, in: windowFrame)
            )
        }
    }

    /// Vision reports boxes in unit coordinates with the origin at the bottom-left of the image.
    private static func frame(of box: CGRect, in windowFrame: CGRect) -> CGRect {
        CGRect(
            x: windowFrame.minX + box.minX * windowFrame.width,
            y: windowFrame.minY + (1 - box.maxY) * windowFrame.height,
            width: box.width * windowFrame.width,
            height: box.height * windowFrame.height
        )
    }
}

/// Runs scans one after another, so two captures are never held in memory at once.
private actor ScanQueue {
    private var last: Task<Void, Never>?

    func run<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let previous = last
        let task = Task {
            await previous?.value
            try Task.checkCancellation()
            return try await work()
        }
        last = Task { _ = try? await task.value }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }
}

/// The shareable windows seen last, by window number.
private final class WindowCache: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [CGWindowID: SCWindow] = [:]
    /// The sizes of the windows that were on screen at that listing.
    private var seen: [CGWindowID: CGSize] = [:]

    subscript(id: CGWindowID) -> SCWindow? {
        lock.lock()
        defer { lock.unlock() }
        return stored[id]
    }

    func hasSeen(_ window: FrontWindow) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return seen[window.id] == window.frame.size
    }

    func replace(with windows: [SCWindow], seen listed: [FrontWindow]) {
        lock.lock()
        defer { lock.unlock() }
        stored = Dictionary(windows.map { ($0.windowID, $0) }) { first, _ in first }
        seen = Dictionary(listed.map { ($0.id, $0.frame.size) }) { first, _ in first }
    }
}
