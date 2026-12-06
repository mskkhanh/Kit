import Foundation
import Testing
@testable import Kylmora

// The gesture layer is three value types and one AppKit shim. Only the value
// types appear here: the shim's whole job is to turn `NSEvent` into them, and a
// test that synthesised events would be testing AppKit.

@Suite("Space switch navigation")
struct SwitchNavigationTests {

    @Test("Wrapping goes round in both directions")
    func wraps() {
        #expect(SwitchNavigation.destination(from: 2, offset: 1, count: 3) == 0)
        #expect(SwitchNavigation.destination(from: 0, offset: -1, count: 3) == 2)
    }

    @Test("A large offset wraps rather than running off the end")
    func wrapsRepeatedly() {
        #expect(SwitchNavigation.destination(from: 0, offset: 7, count: 3) == 1)
        #expect(SwitchNavigation.destination(from: 0, offset: -7, count: 3) == 2)
    }

    @Test("Clamping stops at the ends and reports that nothing moved")
    func clamps() {
        #expect(SwitchNavigation.destination(from: 2, offset: 1, count: 3, wraps: false) == nil)
        #expect(SwitchNavigation.destination(from: 0, offset: -1, count: 3, wraps: false) == nil)
        #expect(SwitchNavigation.destination(from: 0, offset: 1, count: 3, wraps: false) == 1)
    }

    @Test("A single space has nowhere to go, wrapping or not")
    func singleSpace() {
        #expect(SwitchNavigation.destination(from: 0, offset: 1, count: 1) == nil)
        #expect(SwitchNavigation.destination(from: 0, offset: -1, count: 1, wraps: false) == nil)
    }

    @Test("An index outside the list is refused rather than wrapped into range")
    func rejectsBadIndex() {
        #expect(SwitchNavigation.destination(from: 5, offset: 1, count: 3) == nil)
        #expect(SwitchNavigation.destination(from: -1, offset: 1, count: 3) == nil)
    }

    @Test("The strip takes the shorter way round")
    func shortestDistance() {
        // Five spaces, first to last: one step left, not four right.
        #expect(SwitchNavigation.shortestDistance(from: 0, to: 4, count: 5) == -1)
        #expect(SwitchNavigation.shortestDistance(from: 4, to: 0, count: 5) == 1)
        #expect(SwitchNavigation.shortestDistance(from: 0, to: 2, count: 5) == 2)
        #expect(SwitchNavigation.shortestDistance(from: 1, to: 1, count: 5) == 0)
    }
}

@Suite("Recognising a swipe from raw scroll deltas")
struct ScrollSwipeRecogniserTests {
    private func armed() -> ScrollSwipeRecogniser {
        var recogniser = ScrollSwipeRecogniser()
        recogniser.begin(suppressed: false)
        return recogniser
    }

    @Test("A gesture that starts with no movement is still recognised")
    func zeroDeltaStartStillWorks() {
        // This is the whole reason the recogniser exists: the phase-began event
        // on a trackpad carries no delta, so a test made at that moment cannot
        // tell a swipe from a scroll.
        var recogniser = armed()
        #expect(recogniser.update(deltaX: 0, deltaY: 0) == nil)
        for _ in 0..<10 {
            _ = recogniser.update(deltaX: -8, deltaY: 0)
        }
        #expect(recogniser.hasCommitted)
    }

    @Test("Fingers moving left go forward, moving right go back")
    func directionFollowsTheFingers() {
        var left = armed()
        #expect(left.update(deltaX: -60, deltaY: 0) == 1)

        var right = armed()
        #expect(right.update(deltaX: 60, deltaY: 0) == -1)
    }

    @Test("A vertical scroll is left alone, however long it runs")
    func verticalScrollIsNotASwipe() {
        var recogniser = armed()
        for _ in 0..<50 {
            #expect(recogniser.update(deltaX: 0, deltaY: -12) == nil)
        }
        #expect(!recogniser.hasCommitted)
    }

    @Test("A drifting scroll needs to be clearly sideways, not merely sideways")
    func diagonalScrollIsNotASwipe() {
        var recogniser = armed()
        // Travels far enough horizontally, but the finger went further down.
        for _ in 0..<10 {
            #expect(recogniser.update(deltaX: -8, deltaY: -10) == nil)
        }
        #expect(!recogniser.hasCommitted)
    }

    @Test("A short flick is not far enough to switch")
    func shortFlickIsIgnored() {
        var recogniser = armed()
        #expect(recogniser.update(deltaX: -20, deltaY: 0) == nil)
        #expect(!recogniser.hasCommitted)
    }

    @Test("One long swipe switches once, not once every fifty points")
    func commitsOnlyOnce() {
        var recogniser = armed()
        var switches = 0
        for _ in 0..<40 {
            if recogniser.update(deltaX: -20, deltaY: 0) != nil { switches += 1 }
        }
        #expect(switches == 1)
    }

    @Test("A suppressed gesture is left to whoever claimed it")
    func suppressedGestureNeverFires() {
        var recogniser = ScrollSwipeRecogniser()
        recogniser.begin(suppressed: true)
        for _ in 0..<40 {
            #expect(recogniser.update(deltaX: -20, deltaY: 0) == nil)
        }
        #expect(!recogniser.hasCommitted)
    }

    @Test("Ending leaves nothing for the next gesture to inherit")
    func endingResets() {
        var recogniser = armed()
        _ = recogniser.update(deltaX: -40, deltaY: 0)
        recogniser.end()

        recogniser.begin(suppressed: false)
        // The 40 points from last time must not count towards this swipe.
        #expect(recogniser.update(deltaX: -20, deltaY: 0) == nil)
    }
}

@Suite("A swipe measured off a real trackpad")
struct RecordedSwipeTests {
    /// The `.changed` deltas from one deliberate left swipe across a 161-point
    /// sidebar, read out of `KYLMORA_GESTURE_LOG`. Kept verbatim: this is the
    /// gesture that used to do nothing, and the numbers are the evidence.
    private static let leftSwipe: [(CGFloat, CGFloat)] = [
        (-1, 0), (-9, -1), (-14, -1), (-18, -2), (-18, -2),
        (-14, -2), (-12, -2), (-10, -2), (-7, -1), (-7, -1)
    ]

    @Test("The recorded swipe switches, once")
    func recordedSwipeCommits() {
        var recogniser = ScrollSwipeRecogniser()
        recogniser.begin(suppressed: false)

        var offsets: [Int] = []
        for (deltaX, deltaY) in Self.leftSwipe {
            if let offset = recogniser.update(deltaX: deltaX, deltaY: deltaY) {
                offsets.append(offset)
            }
        }
        // Fingers left is forward, and 110 points of travel is one step, not
        // two.
        #expect(offsets == [1])
    }

    @Test("The same gesture reversed goes the other way")
    func recordedSwipeReversed() {
        var recogniser = ScrollSwipeRecogniser()
        recogniser.begin(suppressed: false)

        var offsets: [Int] = []
        for (deltaX, deltaY) in Self.leftSwipe {
            if let offset = recogniser.update(deltaX: -deltaX, deltaY: deltaY) {
                offsets.append(offset)
            }
        }
        #expect(offsets == [-1])
    }

    @Test("The momentum that follows a swipe does not switch again")
    func momentumDoesNotSwitchAgain() {
        var recogniser = ScrollSwipeRecogniser()
        recogniser.begin(suppressed: false)
        for (deltaX, deltaY) in Self.leftSwipe {
            _ = recogniser.update(deltaX: deltaX, deltaY: deltaY)
        }
        // The gesture ends and the trackpad keeps sending momentum deltas.
        recogniser.end()

        // Those arrive with no phase at all, so they never reach the
        // recogniser -- but if they did, a fresh accumulator must still need
        // the full travel before switching again.
        recogniser.begin(suppressed: false)
        #expect(recogniser.update(deltaX: -13, deltaY: 0) == nil)
    }
}
