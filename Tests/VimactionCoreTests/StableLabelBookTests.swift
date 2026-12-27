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
    }

    @Test func dropsTheEntriesUnusedLongest() {
        var book = StableLabelBook(capacity: 2)
        book.remember("S", for: button("Oldest"), bundleID: terminal, now: start)
        book.remember("D", for: button("Old"), bundleID: terminal, now: later(10))
        book.remember("F", for: button("New"), bundleID: terminal, now: later(20))
        #expect(book.entries.map(\.label) == ["D", "F"])
    }

    @Test func neitherTextNorRecognisedTextIsStored() throws {
        var book = StableLabelBook(salt: Data([1]))
        book.remember("S", for: button("Secret plans"), bundleID: terminal, now: start)
        let stored = String(decoding: try JSONEncoder().encode(book.entries), as: UTF8.self)
        #expect(!stored.lowercased().contains("secret"))
        let seen = ElementSnapshot(role: "VisionText", frame: .zero, searchText: "4821-9930", source: .vision)
        let noted = book.remember("D", for: seen, bundleID: terminal, now: start)
        #expect(!noted)
    }

    @Test func aRestoredBookFindsItsLabelsWithTheSameSaltOnly() throws {
        var book = StableLabelBook(salt: Data([1]))
        book.remember("S", for: button("Save"), bundleID: terminal, now: start)
        let entries = StableLabelBook.entries(from: try JSONEncoder().encode(book.entries))
        let elements = [button("Save"), button("Open")]
        var same = StableLabelBook(salt: Data([1]))
        same.restore(entries)
        #expect(same.assign(to: elements, bundleIDs: [terminal, terminal], alphabet: "sdfj") == ["S", "D"])
        var other = StableLabelBook(salt: Data([2]))
        other.restore(entries)
        #expect(other.assign(to: elements, bundleIDs: [terminal, terminal], alphabet: "sdfj") == ["D", "S"])
    }

    @Test func storedDataIsCheckedBeforeItIsUsed() throws {
        let hash = String(repeating: "a", count: 64)
        func entry(label: String, fingerprint: String) -> StableLabelEntry {
            StableLabelEntry(bundleID: terminal, fingerprint: fingerprint, label: label, lastUsed: start)
        }
        let bad = [entry(label: "1", fingerprint: hash), entry(label: "S", fingerprint: "AXButton|save")]
        #expect(StableLabelBook.entries(from: try JSONEncoder().encode(bad)).isEmpty)
        let many = (0..<2100).map { _ in entry(label: "S", fingerprint: hash) }
        #expect(StableLabelBook.entries(from: try JSONEncoder().encode(many)).count == 2000)
        #expect(StableLabelBook.entries(from: Data(count: StableLabelBook.maximumStoredSize + 1)).isEmpty)
    }
}
