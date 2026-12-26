// SPDX-License-Identifier: GPL-3.0-only

import CoreGraphics
import Testing

@testable import VimactionCore

@Suite struct StableLabelsTests {
    func button(_ text: String, path: String? = nil) -> ElementSnapshot {
        ElementSnapshot(role: "AXButton", frame: .zero, searchText: text, stableIdentity: path)
    }

    @Test func anElementWithTextIsKnownByItsTextWhereverItSits() {
        #expect(StableLabels.fingerprint(of: button("Save File")) == "AXButton|savefile")
        // The same button under another window title or after a banner appeared above it.
        #expect(
            StableLabels.fingerprint(of: button("Save File", path: "AXWindow[0]/AXGroup[1]/AXButton[0]"))
                == StableLabels.fingerprint(of: button("Save File", path: "AXWindow[0]/AXGroup[2]/AXButton[3]")))
    }

    @Test func anElementWithoutTextIsKnownByItsPlace() {
        #expect(
            StableLabels.fingerprint(of: button("  ", path: "AXWindow[0]/AXToolbar[0]/AXButton[2]"))
                == "AXButton@AXWindow[0]/AXToolbar[0]/AXButton[2]")
        #expect(
            StableLabels.fingerprint(of: button("", path: "AXWindow[0]/AXToolbar[0]/AXButton[2]"))
                != StableLabels.fingerprint(of: button("", path: "AXWindow[0]/AXToolbar[0]/AXButton[3]")))
        #expect(StableLabels.fingerprint(of: button("  ")) == nil)
    }

    @Test func rememberedLabelIsReused() {
        let fingerprints: [String?] = ["a", "b", "c"]
        let plain = StableLabels.assign(fingerprints: fingerprints, alphabet: "sdf", memory: [:])
        // The generator hands labels out in sorted order.
        #expect(plain == ["D", "F", "S"])

        let remembered = StableLabels.assign(fingerprints: fingerprints, alphabet: "sdf", memory: ["a": "S"])
        #expect(remembered[0] == "S")
        #expect(Set(remembered) == ["S", "D", "F"])
    }

    @Test func labelOutsideTheGeneratedSetIsIgnored() {
        let labels = StableLabels.assign(fingerprints: ["a", nil], alphabet: "sdf", memory: ["a": "ZZ"])
        #expect(labels == ["D", "S"])
    }

    @Test func twoElementsCannotShareARememberedLabel() {
        let labels = StableLabels.assign(fingerprints: ["a", "a", "b"], alphabet: "sdf", memory: ["a": "F"])
        #expect(labels[0] == "F")
        #expect(Set(labels).count == 3)
    }

    @Test func theFirstElementsGetTheShortLabels() {
        // Six elements over three letters: some labels have one letter, the rest two.
        let labels = StableLabels.assign(fingerprints: [String?](repeating: nil, count: 6), alphabet: "sdf", memory: [:])
        #expect(Set(labels).count == 6)
        #expect(labels.map(\.count) == labels.map(\.count).sorted())
        #expect(labels.first?.count == 1)
        #expect(labels.last?.count == 2)
    }

    @Test func noFirstLabelStartsWithTheExcludedLead() {
        let labels = StableLabels.assign(
            fingerprints: (0..<30).map { "e\($0)" }, alphabet: "sdfj", memory: ["e0": "JS"], excludedLead: "j")
        #expect(Set(labels).count == 30)
        #expect(labels.allSatisfy { !$0.isEmpty && !$0.hasPrefix("J") })
    }

    @Test func secondaryLabelsStartWithTheLeadAndHaveAtLeastThreeLetters() {
        #expect(StableLabels.secondaryLead(alphabet: "sdfj") == "J")
        let first = StableLabels.assign(fingerprints: (0..<10).map { "e\($0)" }, alphabet: "sdfj", memory: [:], excludedLead: "J")
        let second = StableLabels.secondaryLabels(count: 20, alphabet: "sdfj", lead: "J", avoiding: first)
        #expect(second.count == 20)
        #expect(second.allSatisfy { $0.hasPrefix("J") && $0.count >= 3 })

        // Together the two sets still hold no label that begins another.
        let all = first + second
        #expect(Set(all).count == all.count)
        for label in all {
            #expect(!all.contains { $0 != label && $0.hasPrefix(label) })
        }
    }

    @Test func secondaryLabelsSteerClearOfAnExistingLabelWithTheSameLead() {
        let second = StableLabels.secondaryLabels(count: 14, alphabet: "sdfj", lead: "J", avoiding: ["JSS", "D"])
        #expect(second.count == 14)
        #expect(!second.contains("JSS"))
        #expect(second.allSatisfy { !$0.hasPrefix("JSS") && !"JSS".hasPrefix($0) })
        #expect(StableLabels.secondaryLabels(count: 0, alphabet: "sdfj", lead: "J", avoiding: []).isEmpty)
    }
}
