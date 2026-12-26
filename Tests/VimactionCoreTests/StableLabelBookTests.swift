// SPDX-License-Identifier: GPL-3.0-only

import CoreGraphics
import Foundation
import Testing

@testable import VimactionCore

@Suite struct StableLabelBookTests {
    let terminal = "com.apple.Terminal"
    let start = Date(timeIntervalSinceReferenceDate: 1000)

    func button(_ text: String) -> ElementSnapshot {
        ElementSnapshot(role: "AXButton", frame: .zero, searchText: text)
    }

    func later(_ seconds: TimeInterval) -> Date {
        start.addingTimeInterval(seconds)
    }

    @Test func aFirstClickAddsAnEntry() {
        var book = StableLabelBook()
        let result1 = book.remember("S", for: button("Save"), bundleID: terminal, now: start)
        #expect(result1)
        #expect(book.entries.count == 1)
        #expect(book.entries[0].label == "S")
    }

    @Test func everyFurtherClickTakesTheNewLabel() {
        var book = StableLabelBook()
        book.remember("S", for: button("Save"), bundleID: terminal, now: start)
        book.remember("D", for: button("Save"), bundleID: terminal, now: later(60))
        #expect(book.entries.count == 1)
        #expect(book.entries[0].label == "D")
        #expect(book.entries[0].lastUsed == later(60))
    }

    @Test func theSameTextInAnotherApplicationIsAnotherEntry() {
        var book = StableLabelBook()
        book.remember("S", for: button("Save"), bundleID: terminal, now: start)
        book.remember("S", for: button("Save"), bundleID: "com.apple.TextEdit", now: start)
        #expect(book.entries.count == 2)
    }

    @Test func anElementThatCannotBeToldApartIsNotRemembered() {
        var book = StableLabelBook()
        let result2 = book.remember("S", for: button(""), bundleID: terminal, now: start)
        #expect(!result2)
        let result3 = book.remember("S", for: button("Save"), bundleID: "", now: start)
        #expect(!result3)
        #expect(book.entries.isEmpty)
    }

    @Test func assignsRememberedLabelsPerApplication() {
        var book = StableLabelBook()
        book.remember("S", for: button("Save"), bundleID: terminal, now: start)

        let elements = [button("Save"), button("Save")]
        let labels = book.assign(to: elements, bundleIDs: [terminal, "com.apple.TextEdit"], alphabet: "sdfj")
        #expect(labels[0] == "S")
        // The same text in another application has no remembered label.
        #expect(labels[1] != "S")
        #expect(book.assign(to: elements, bundleIDs: [terminal, terminal], alphabet: "sdfj", reserve: 4).count == 6)
    }

    @Test func dropsTheEntriesUnusedLongest() {
        var book = StableLabelBook(capacity: 2)
        book.remember("S", for: button("Oldest"), bundleID: terminal, now: start)
        book.remember("D", for: button("Old"), bundleID: terminal, now: later(10))
        book.remember("F", for: button("New"), bundleID: terminal, now: later(20))
        #expect(book.entries.map(\.label) == ["D", "F"])
    }
}
