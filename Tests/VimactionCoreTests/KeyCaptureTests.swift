// SPDX-License-Identifier: GPL-3.0-only

import Testing

@testable import VimactionCore

@Suite struct KeyCaptureTests {
    @Test func stoppingWithNothingHeldTurnsTheTapOff() {
        var capture = KeyCapture()
        #expect(!capture.needsTap)
        capture.start()
        #expect(capture.needsTap)
        capture.stop()
        #expect(!capture.needsTap)
    }

    @Test func aSwallowedKeyKeepsTheTapOnUntilItIsReleased() {
        var capture = KeyCapture()
        capture.start()
        capture.swallow(1)
        capture.stop()
        #expect(capture.needsTap)
        #expect(!capture.isCapturing)
        let other = capture.release(2)
        #expect(!other)
        let swallowed = capture.release(1)
        #expect(swallowed)
        #expect(!capture.needsTap)
    }

    @Test func aReleaseThatNeverComesExpires() {
        var capture = KeyCapture()
        capture.start()
        capture.swallow(1)
        capture.expire()
        #expect(capture.holds(1))
        capture.stop()
        capture.expire()
        #expect(!capture.needsTap)
    }

    @Test func aNewCaptureForgetsTheOldKeys() {
        var capture = KeyCapture()
        capture.start()
        capture.swallow(1)
        capture.stop()
        capture.start()
        #expect(!capture.holds(1))
    }

    @Test func onlyAScrollThatMovesSomethingCounts() {
        #expect(!KeyCapture.isScroll(deltas: [0, 0, 0, 0]))
        #expect(KeyCapture.isScroll(deltas: [0, -3, 0, 0]))
        #expect(KeyCapture.isScroll(deltas: [0, 0, 0.25, 0]))
    }
}
