// SPDX-License-Identifier: GPL-3.0-only
// The hintability rules are derived from ElementTree.swift in Vimac
// (https://github.com/nchudleigh/vimac), Copyright © 2021 Dexter Leng, licensed under GPL-3.0.

import CoreGraphics

public enum ElementSource: Sendable, Equatable {
    case window
    case menuBar
    case menuBarExtra
    case notification
    case dock
    case vision
    case menu
}

/// An immutable description of one on-screen element. Frames use accessibility coordinates:
/// origin at the top-left of the primary display, y growing downward.
public struct ElementSnapshot: Sendable, Equatable {
    public let role: String
    public let frame: CGRect
    /// The part of `frame` that is not clipped by ancestors.
    public let clippedFrame: CGRect
    public let actions: [String]
    public let searchText: String
    public let source: ElementSource
    /// The element's place in its window's accessibility tree, which identifies it when it has no text.
    public let stableIdentity: String?

    public init(
        role: String,
        frame: CGRect,
        clippedFrame: CGRect? = nil,
        actions: [String] = [],
        searchText: String = "",
        source: ElementSource = .window,
        stableIdentity: String? = nil
    ) {
        self.role = role
        self.frame = frame
        self.clippedFrame = clippedFrame ?? frame
        self.actions = actions
        self.searchText = searchText
        self.source = source
        self.stableIdentity = stableIdentity
    }

    /// Where a click lands and where the label is drawn.
    public var clickPoint: CGPoint {
        // A link can wrap over several lines, so its centre may be empty space.
        // Vimac clicks just inside the bottom-left corner instead, which is kept here.
        if role == "AXLink" {
            let point = CGPoint(x: frame.minX + 5, y: frame.maxY - 5)
            // A link can be clipped by a scroll area. Keep its preferred point when visible,
            // otherwise move it just inside the visible bounds.
            let xInset = min(1, clippedFrame.width / 2)
            let yInset = min(1, clippedFrame.height / 2)
            return CGPoint(
                x: min(max(point.x, clippedFrame.minX + xInset), clippedFrame.maxX - xInset),
                y: min(max(point.y, clippedFrame.minY + yInset), clippedFrame.maxY - yInset)
            )
        }
        return CGPoint(x: clippedFrame.midX, y: clippedFrame.midY)
    }

    /// The items of open menus accept an accessibility press and then do nothing, so they
    /// are clicked with the mouse.
    public var clicksWithMouse: Bool {
        source == .menu || role == "AXMenuItem"
    }

    /// The click point once the element is at `current`, which may not be where it was read.
    public func clickPoint(inCurrentFrame current: CGRect) -> CGPoint {
        guard current.size == frame.size else { return ElementSnapshot(role: role, frame: current).clickPoint }
        return CGPoint(x: clickPoint.x + current.minX - frame.minX, y: clickPoint.y + current.minY - frame.minY)
    }

    /// Where the mouse may click this element, or nil when it must not. An application says
    /// where its elements are, so the click may not leave the place its label was drawn on.
    /// - Parameters:
    ///   - isInFront: whether its window is the one a click would land on.
    ///   - hasHandle: whether it came from accessibility, so that its frame can be read again.
    ///   - currentFrame: that frame now, nil when it has none any more.
    ///   - windowFrame: where its window is now; only asked of an element in a window.
    ///   - displays: the bounds of the displays.
    public func mousePoint(
        isInFront: Bool, hasHandle: Bool, currentFrame: CGRect?, windowFrame: CGRect?, displays: [CGRect]
    ) -> CGPoint? {
        guard isInFront else { return nil }
        var point = clickPoint
        if hasHandle {
            guard let currentFrame else { return nil }
            let overlap = currentFrame.intersection(clippedFrame)
            guard !overlap.isNull, !overlap.isEmpty else { return nil }
            point = clickPoint(inCurrentFrame: currentFrame)
            guard overlap.contains(point) else { return nil }
            if source == .window {
                guard windowFrame?.contains(point) == true else { return nil }
            }
        }
        return displays.contains { $0.contains(point) } ? point : nil
    }
}

public enum Hintability {
    /// Actions that every element advertises and that do not make it worth a label.
    static let ignoredActions: Set<String> = [
        "AXShowMenu", "AXScrollToVisible", "AXShowDefaultUI", "AXShowAlternateUI",
    ]

    static let excludedRoles: Set<String> = ["AXWindow", "AXScrollArea", "AXMenu"]

    /// Whether elements of this role never get a label, whatever actions they have.
    public static func isExcluded(role: String) -> Bool {
        excludedRoles.contains(role)
    }

    public static func isActionable(actions: [String]) -> Bool {
        actions.contains { !ignoredActions.contains($0) }
    }

    /// Returns the indices of the nodes that get a label, in depth-first order from `root`.
    ///
    /// A node is hintable when it has a meaningful action, or when it is a row
    /// with no hintable descendant (so that plain list rows stay clickable).
    public static func hintableIndices(
        roles: [String],
        actions: [[String]],
        children: [[Int]],
        root: Int
    ) -> [Int] {
        guard roles.indices.contains(root) else { return [] }
        var hintable = [Bool](repeating: false, count: roles.count)
        var descendantCount = [Int](repeating: 0, count: roles.count)

        // Children before parents, without recursion.
        var order: [Int] = []
        var stack = [root]
        while let node = stack.popLast() {
            order.append(node)
            stack.append(contentsOf: children[node])
        }

        for node in order.reversed() {
            var count = 0
            for child in children[node] {
                count += descendantCount[child] + (hintable[child] ? 1 : 0)
            }
            descendantCount[node] = count

            if excludedRoles.contains(roles[node]) { continue }
            hintable[node] =
                isActionable(actions: actions[node])
                || (roles[node] == "AXRow" && count == 0)
        }

        return order.filter { hintable[$0] }
    }
}
