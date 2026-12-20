import Foundation
import Testing
@testable import Aero

@Test func seerSwipeKeepsThePreviewAndReleaseInTheSameDirection() {
    let start = SeerReviewSwipe.idle.moved(CGSize(width: 18, height: 0), on: 1)
    #expect(start.grade == nil)
    let ready = start.moved(CGSize(width: 64, height: 0), on: 1)
    #expect(ready.grade == .good)
    let up = ready.moved(CGSize(width: 108, height: -79), on: 1)
    #expect(up.grade == .hard)
    let center = up.moved(CGSize(width: 110, height: -15), on: 1)
    #expect(center.grade == .good)
    let down = center.moved(CGSize(width: 100, height: 85), on: 1)
    #expect(down.grade == .easy)
    #expect(down.moved(.zero, on: 1).grade == nil)
    #expect(ready.moved(CGSize(width: 63, height: 0), on: 1).grade == nil)
    #expect(start.moved(CGSize(width: -64, height: 0), on: 1).grade == .again)
    #expect(start.moved(CGSize(width: -125, height: 60), on: 1).grade == .again)
}

@Test func seerSwipeCannotTurnScrollingOrAReplacedFaceIntoAGrade() {
    let swipe = CGSize(width: 118, height: 5)
    let scroll = SeerReviewSwipe.idle.moved(CGSize(width: 6, height: 20), on: 1)
    #expect(scroll.moved(swipe, on: 1) == .cancelled)
    let tracking = SeerReviewSwipe.idle.moved(swipe, on: 1)
    #expect(tracking.moved(swipe, on: 2) == .cancelled)
    #expect(tracking.moved(CGSize(width: 72, height: 170), on: 1).grade == nil)
}
