// SPDX-License-Identifier: GPL-3.0-only

import CoreGraphics
import CoreText
@preconcurrency import ScreenCaptureKit
import Vision

/// A piece of text found in a screenshot. `frame` uses accessibility coordinates.
public struct TextRegion: Sendable, Equatable {
    public let text: String
    public let frame: CGRect
}

/// Finds text in a window by looking at its pixels. Everything runs on the device,
/// and the screenshot only ever exists in memory.
public enum ScreenTextDetector {
    /// The most pixels one capture may hold, which bounds the memory of a scan.
    private static let maximumPixels: CGFloat = 2560 * 1440
    private static let queue = ScanQueue()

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
            _ = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        }
    }

    /// Recognises the text in the window of `pid` whose frame is `windowFrame`. Scans run one
    /// at a time. Returns nothing when that window cannot be found.
    public static func textRegions(pid: pid_t, windowFrame: CGRect) async throws -> [TextRegion] {
        try await queue.run { try await scan(pid: pid, windowFrame: windowFrame) }
    }

    private static func scan(pid: pid_t, windowFrame: CGRect) async throws -> [TextRegion] {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        guard
            let window = content.windows.first(where: {
                $0.owningApplication?.processID == pid && isSame($0.frame, windowFrame)
            })
        else { return [] }

        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = CGFloat(filter.pointPixelScale)
        let width = window.frame.width * scale
        let height = window.frame.height * scale
        // Shrinks both sides alike when the window has more pixels than the cap.
        let shrink = min(1, (maximumPixels / max(width * height, 1)).squareRoot())
        let configuration = SCStreamConfiguration()
        configuration.width = Int(width * shrink)
        configuration.height = Int(height * shrink)
        configuration.showsCursor = false
        // Without this the image is padded by the window shadow and no longer maps onto the frame.
        configuration.ignoreShadowsSingleWindow = true

        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        return try await recognize(image, windowFrame: window.frame)
    }

    /// Screen coordinates from the two APIs can differ by a fraction of a point.
    private static func isSame(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 4 && abs(a.minY - b.minY) < 4
            && abs(a.width - b.width) < 4 && abs(a.height - b.height) < 4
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
