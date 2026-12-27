// SPDX-License-Identifier: GPL-3.0-only

import CoreGraphics
import Testing

@testable import VimactionCore

@Suite struct ClickPointTests {
    let button = ElementSnapshot(role: "AXButton", frame: CGRect(x: 100, y: 100, width: 80, height: 20))

    @Test func theMouseClicksWhereTheElementIsNow() {
        let moved = CGRect(x: 100, y: 300, width: 80, height: 20)
        #expect(button.mousePoint(isInFront: true, hasHandle: true, currentFrame: moved) == CGPoint(x: 140, y: 310))
        let resized = CGRect(x: 0, y: 0, width: 40, height: 10)
        #expect(button.mousePoint(isInFront: true, hasHandle: true, currentFrame: resized) == CGPoint(x: 20, y: 5))
    }

    @Test func aClippedElementKeepsItsVisiblePoint() {
        let element = ElementSnapshot(
            role: "AXButton", frame: CGRect(x: 0, y: 0, width: 100, height: 100),
            clippedFrame: CGRect(x: 0, y: 0, width: 100, height: 40))
        let moved = CGRect(x: 10, y: 10, width: 100, height: 100)
        #expect(element.clickPoint(inCurrentFrame: moved) == CGPoint(x: 60, y: 30))
    }

    @Test func thereIsNoClickWithoutAFrameOrOutsideTheFrontWindow() {
        #expect(button.mousePoint(isInFront: true, hasHandle: true, currentFrame: nil) == nil)
        #expect(button.mousePoint(isInFront: true, hasHandle: true, currentFrame: .zero) == nil)
        #expect(button.mousePoint(isInFront: false, hasHandle: true, currentFrame: button.frame) == nil)
        #expect(button.mousePoint(isInFront: false, hasHandle: false, currentFrame: nil) == nil)
    }

    @Test func recognisedTextIsClickedWhereItWasSeen() {
        #expect(button.mousePoint(isInFront: true, hasHandle: false, currentFrame: nil) == button.clickPoint)
    }
}
