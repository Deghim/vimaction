// SPDX-License-Identifier: GPL-3.0-only

import CoreGraphics
import Testing

@testable import VimactionCore

@Suite struct RecognitionBudgetTests {
    let size = CGSize(width: 1000, height: 800)

    func isAbout(_ share: Double?, _ expected: Double) -> Bool {
        share.map { abs($0 - expected) < 0.0001 } ?? false
    }

    @Test func eachMissLowersTheShareAndTheThirdStops() {
        var budget = RecognitionBudget()
        let first = budget.share(window: 1, size: size)
        #expect(isAbout(first, 1))
        budget.missed(window: 1)
        let second = budget.share(window: 1, size: size)
        #expect(isAbout(second, 0.6))
        budget.missed(window: 1)
        let third = budget.share(window: 1, size: size)
        #expect(isAbout(third, 0.36))
        budget.missed(window: 1)
        let stopped = budget.share(window: 1, size: size)
        #expect(stopped == nil)
    }

    @Test func arrivingKeepsTheLowerShareAndForgetsTheMisses() {
        var budget = RecognitionBudget()
        _ = budget.share(window: 1, size: size)
        budget.missed(window: 1)
        budget.missed(window: 1)
        budget.arrived(window: 1)
        budget.missed(window: 1)
        let share = budget.share(window: 1, size: size)
        #expect(isAbout(share, 0.36))
    }

    @Test func aNewSizeStartsAgainAndOtherWindowsAreNotAffected() {
        var budget = RecognitionBudget()
        _ = budget.share(window: 1, size: size)
        for _ in 0..<3 { budget.missed(window: 1) }
        let other = budget.share(window: 2, size: size)
        #expect(isAbout(other, 1))
        let resized = budget.share(window: 1, size: CGSize(width: 500, height: 800))
        #expect(isAbout(resized, 1))
    }
}
