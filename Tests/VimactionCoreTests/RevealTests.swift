// SPDX-License-Identifier: GPL-3.0-only

import CoreGraphics
import Testing

@testable import VimactionCore

@Suite struct RevealTests {
    @Test func showsOnceEverythingThatArrivedByRank() {
        var batch = RevealBatch<String>()
        batch.expect(2)
        batch.expect(1)
        let text = batch.add(["text"], rank: 2)
        #expect(text)
        #expect(!batch.isComplete)
        let window = batch.add(["window"], rank: 1)
        #expect(window)
        #expect(batch.isComplete)
        let shown = batch.reveal()
        #expect(shown == ["window", "text"])
        let again = batch.reveal()
        #expect(again == nil)
    }

    @Test func turnsAwayWhatArrivesAfterTheReveal() {
        var batch = RevealBatch<String>()
        batch.expect(1)
        batch.expect(2)
        batch.add(["window"], rank: 1)
        let shown = batch.reveal()
        #expect(shown == ["window"])
        let late = batch.add(["late"], rank: 2)
        #expect(!late)
        let again = batch.reveal()
        #expect(again == nil)
    }

    @Test func dropsRepeatedFramesAndTextAlreadyCovered() {
        func element(_ source: ElementSource, x: CGFloat) -> ElementSnapshot {
            ElementSnapshot(role: "AXButton", frame: CGRect(x: x, y: 0, width: 100, height: 30), source: source)
        }
        let elements = [element(.window, x: 0), element(.vision, x: 10), element(.menu, x: 0), element(.vision, x: 500)]
        #expect(VisionMerge.unique(elements) == [0, 3])
    }
}
