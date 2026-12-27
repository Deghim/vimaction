// SPDX-License-Identifier: GPL-3.0-only

import CoreGraphics
import Testing

@testable import VimactionCore

@Suite struct ClickPointTests {
    let button = ElementSnapshot(role: "AXButton", frame: CGRect(x: 100, y: 100, width: 80, height: 20))
    let window = CGRect(x: 0, y: 0, width: 800, height: 600)
    let displays = [CGRect(x: 0, y: 0, width: 1000, height: 800)]

    func point(_ element: ElementSnapshot, now frame: CGRect?, window: CGRect? = nil, inFront: Bool = true) -> CGPoint? {
        element.mousePoint(
            isInFront: inFront, hasHandle: true, currentFrame: frame, windowFrame: window ?? self.window, displays: displays)
    }

    @Test func anElementThatMovedALittleIsClickedWhereItIsNow() {
        #expect(point(button, now: CGRect(x: 130, y: 105, width: 80, height: 20)) == CGPoint(x: 170, y: 115))
    }

    @Test func aFrameElsewhereIsNotClicked() {
        #expect(point(button, now: CGRect(x: 700, y: 20, width: 40, height: 20)) == nil)
        // It still overlaps, but the point to click lies outside what was labelled.
        #expect(point(button, now: CGRect(x: 170, y: 100, width: 80, height: 20)) == nil)
    }

    @Test func thePointMustBeOnADisplayAndInsideTheWindow() {
        let edge = ElementSnapshot(role: "AXButton", frame: CGRect(x: 960, y: 100, width: 80, height: 20))
        #expect(point(edge, now: edge.frame, window: CGRect(x: 900, y: 0, width: 200, height: 600)) == nil)
        #expect(point(button, now: button.frame, window: CGRect(x: 0, y: 0, width: 120, height: 600)) == nil)
    }

    @Test func aClippedElementKeepsItsVisiblePoint() {
        let element = ElementSnapshot(
            role: "AXButton", frame: CGRect(x: 0, y: 0, width: 100, height: 100),
            clippedFrame: CGRect(x: 0, y: 0, width: 100, height: 40))
        let moved = CGRect(x: 10, y: 10, width: 100, height: 100)
        #expect(element.clickPoint(inCurrentFrame: moved) == CGPoint(x: 60, y: 30))
    }

    @Test func thereIsNoClickWithoutAFrameOrOutsideTheFrontWindow() {
        #expect(point(button, now: nil) == nil)
        #expect(point(button, now: .zero) == nil)
        #expect(point(button, now: button.frame, inFront: false) == nil)
    }

    @Test func recognisedTextIsClickedWhereItWasSeen() {
        let found = button.mousePoint(isInFront: true, hasHandle: false, currentFrame: nil, windowFrame: nil, displays: displays)
        #expect(found == button.clickPoint)
    }
}
