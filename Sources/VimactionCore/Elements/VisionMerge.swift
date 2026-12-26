// SPDX-License-Identifier: GPL-3.0-only

import CoreGraphics

/// Combines text found on screen with the elements the accessibility tree already provides.
public enum VisionMerge {
    public static func intersectionOverUnion(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let intersection = a.intersection(b)
        guard !intersection.isNull, !intersection.isEmpty else { return 0 }
        let overlap = intersection.width * intersection.height
        let union = a.width * a.height + b.width * b.height - overlap
        return union > 0 ? overlap / union : 0
    }

    /// Returns the regions worth a label of their own.
    ///
    /// A region is dropped when it is tiny, when it overlaps an existing element heavily, or when
    /// its centre lies inside one: that is the title of a button which already has a label.
    public static func newRegions(
        _ regions: [CGRect],
        existing: [CGRect],
        minimumSide: CGFloat = 8,
        overlapThreshold: CGFloat = 0.5
    ) -> [Int] {
        regions.indices.filter { index in
            let region = regions[index]
            guard region.width >= minimumSide, region.height >= minimumSide else { return false }
            let center = CGPoint(x: region.midX, y: region.midY)
            return !existing.contains { frame in
                frame.contains(center) || intersectionOverUnion(frame, region) > overlapThreshold
            }
        }
    }

    /// The indices of the elements worth a label: one per frame, and no recognised text where
    /// an element from accessibility already is.
    public static func unique(_ elements: [ElementSnapshot]) -> [Int] {
        let labelled = elements.filter { $0.source != .vision }.map(\.clippedFrame)
        // A menu hides what is behind it, between its items too.
        let covering = labelled + menuAreas(of: elements)
        let text = elements.indices.filter { elements[$0].source == .vision }
        let keptText = Set(newRegions(text.map { elements[$0].frame }, existing: covering).map { text[$0] })
        var seen = Set<[CGFloat]>()
        return elements.indices.filter { index in
            let element = elements[index]
            if element.source == .vision { return keptText.contains(index) }
            let frame = element.clippedFrame
            return seen.insert([frame.minX, frame.minY, frame.width, frame.height]).inserted
        }
    }

    /// The area of each open menu, taken from its items, which share their left edge and width.
    static func menuAreas(of elements: [ElementSnapshot]) -> [CGRect] {
        var areas: [[CGFloat]: CGRect] = [:]
        for element in elements where element.source == .menu {
            let frame = element.clippedFrame
            let column = [frame.minX, frame.width]
            areas[column] = areas[column]?.union(frame) ?? frame
        }
        return Array(areas.values)
    }
}
