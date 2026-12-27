// SPDX-License-Identifier: GPL-3.0-only

import Testing

@testable import VimactionCore

@Suite struct PartialTests {
    @Test func whatWasCollectedSoFarIsAWholeTree() {
        var record = TreeRecord<String>()
        let window = record.append("AXWindow", under: nil)
        let group = record.append("AXGroup", under: window)
        record.append("AXButton", under: group)
        // The walk stops here, with the group and the window still unfinished.
        let found = Hintability.hintableIndices(
            roles: record.values, actions: [[], [], ["AXPress"]], children: record.children, root: 0)
        #expect(found == [2])
    }

    @Test func otherWindowsOfTheFrontApplicationWaitForItsFrontWindow() {
        var order = FrontFirst<String>()
        let other = order.submit("another application", sameApplication: false)
        #expect(other == "another application")
        let first = order.submit("second window", sameApplication: true)
        #expect(first == nil)
        let second = order.submit("third window", sameApplication: true)
        #expect(second == nil)
        let released = order.frontFinished()
        #expect(released == ["second window", "third window"])
        let later = order.submit("listed late", sameApplication: true)
        #expect(later == "listed late")
    }

    @Test func releasingItDropsTheWorkItHolds() {
        final class Held {}
        weak var held: Held?
        var order = FrontFirst<() -> Void>()
        do {
            let object = Held()
            held = object
            _ = order.submit({ _ = object }, sameApplication: true)
        }
        let isKept = held != nil
        #expect(isKept)
        order = FrontFirst()
        let isDropped = held == nil
        #expect(isDropped)
    }

    @Test func findsTheNearestMatchingAncestorWithinTheLimit() {
        let parent: (Int) -> Int? = { $0 > 0 ? $0 - 1 : nil }
        #expect(Ancestors.first(above: 10, limit: 200, parent: parent, matches: { $0 == 2 || $0 == 1 }) == 2)
        #expect(Ancestors.first(above: 10, limit: 3, parent: parent, matches: { $0 == 2 }) == nil)
        #expect(Ancestors.first(above: 10, limit: 200, parent: parent, matches: { $0 == 99 }) == nil)
        // A tree that loops on itself still ends.
        #expect(Ancestors.first(above: 1, limit: 200, parent: { $0 }, matches: { $0 == 2 }) == nil)
    }

    @Test func aVeryDeepTreeStopsAtTheLimitAndKeepsWhatItHas() {
        var record = TreeRecord<Int>()
        func walk(_ depth: Int, under parent: Int?) {
            guard depth < 2000, let index = record.append(depth, under: parent) else { return }
            walk(depth + 1, under: index)
        }
        walk(0, under: nil)
        #expect(record.values.count == TreeRecord<Int>.maximumDepth)
    }
}
