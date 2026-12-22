import Foundation
import Testing
@testable import Aero

@Test func seerSwipeKeepsThePreviewAndReleaseInTheSameDirection() {
    let start = SeerReviewSwipe.idle.moved(CGSize(width: 18, height: 0), on: 1)
    #expect(start.grade == nil)
    let ready = start.moved(CGSize(width: 64, height: 0), on: 1)
    #expect(ready.grade == .good)
    let up = ready.moved(CGSize(width: 108, height: -108), on: 1)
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

@Test func seerRightSwipeKeepsThumbArcsAndBothDeadzoneEdgesGood() {
    func grade(_ x: CGFloat, _ y: CGFloat) -> SeerGrade? {
        SeerReviewSwipe.idle.moved(CGSize(width: x, height: y), on: 1).grade
    }
    #expect(grade(100, -50) == .good)
    #expect(grade(100, 50) == .good)
    #expect(grade(108, -79) == .good)
    #expect(grade(112, 89) == .good)
    #expect(grade(100, -80) == .good)
    #expect(grade(100, 80) == .good)
    #expect(grade(100, -81) == .hard)
    #expect(grade(100, 81) == .easy)
}

@Test func seerSwipeRequiresHorizontalTravelAndStopsAtTheScrollBoundary() {
    func swipe(_ x: CGFloat, _ y: CGFloat) -> SeerReviewSwipe {
        SeerReviewSwipe.idle.moved(CGSize(width: x, height: y), on: 1)
    }
    #expect(swipe(63, -63).grade == nil)
    #expect(swipe(-63, 63).grade == nil)
    #expect(swipe(64, -64).grade == .hard)
    #expect(swipe(64, 64).grade == .easy)
    #expect(swipe(-64, 64).grade == .again)
    #expect(swipe(-100, -135).grade == .again)
    #expect(swipe(-100, 135).grade == .again)
    #expect(swipe(100, -135).grade == .hard)
    #expect(swipe(100, 135).grade == .easy)
    #expect(swipe(100, -136) == .cancelled)
    #expect(swipe(-100, 136) == .cancelled)
}

@Test func seerSwipeReleaseLocksTheLastActivePill() {
    let center = CGSize(width: 100, height: 80)
    let diagonal = CGSize(width: 100, height: 81)
    let good = SeerReviewSwipe.idle.moved(center, on: 1)
    #expect(good.gradeOnRelease(diagonal, on: 1) == .good)
    let easy = good.moved(diagonal, on: 1)
    #expect(easy.gradeOnRelease(center, on: 1) == .easy)
    let hard = easy.moved(CGSize(width: 100, height: -81), on: 1)
    #expect(hard.gradeOnRelease(CGSize(width: 100, height: -80), on: 1) == .hard)
    let again = hard.moved(CGSize(width: -100, height: 0), on: 1)
    #expect(again.gradeOnRelease(CGSize(width: -100, height: -100), on: 1) == .again)
}

@Test func seerSwipeReleaseRequiresAnActivePreviewAndAValidFinalPosition() {
    let ready = CGSize(width: 64, height: 0)
    let short = CGSize(width: 63, height: 0)
    let scroll = CGSize(width: 64, height: 90)
    let swipe = SeerReviewSwipe.idle.moved(ready, on: 1)
    #expect(SeerReviewSwipe.idle.gradeOnRelease(ready, on: 1) == nil)
    #expect(swipe.moved(short, on: 1).gradeOnRelease(ready, on: 1) == nil)
    #expect(swipe.moved(scroll, on: 1).gradeOnRelease(ready, on: 1) == nil)
    #expect(swipe.gradeOnRelease(short, on: 1) == nil)
    #expect(swipe.gradeOnRelease(scroll, on: 1) == nil)
    #expect(swipe.gradeOnRelease(CGSize(width: -64, height: 0), on: 1) == nil)
    #expect(swipe.gradeOnRelease(ready, on: 2) == nil)
}

@Test func seerSwipeCannotTurnScrollingOrAReplacedFaceIntoAGrade() {
    let swipe = CGSize(width: 118, height: 5)
    let scroll = SeerReviewSwipe.idle.moved(CGSize(width: 6, height: 20), on: 1)
    #expect(scroll.moved(swipe, on: 1) == .cancelled)
    let tracking = SeerReviewSwipe.idle.moved(swipe, on: 1)
    #expect(tracking.moved(swipe, on: 2) == .cancelled)
    #expect(tracking.moved(CGSize(width: 72, height: 170), on: 1).grade == nil)
}

@Test func seerPaperFollowsTheDragAndDepartsAlongTheReleasedHeading() {
    let straight = SeerReviewSwipe.idle.moved(CGSize(width: 110, height: 0), on: 1)
    let up = straight.moved(CGSize(width: 110, height: -83), on: 1)
    let down = up.moved(CGSize(width: 110, height: 83), on: 1)
    let left = straight.moved(CGSize(width: -110, height: 0), on: 1)
    #expect(straight.offset.height == 0 && straight.departure.dy == 0)
    #expect(up.offset.height < 0 && up.rotation < 0 && up.departure.dy < 0)
    #expect(down.offset.height > 0 && down.rotation > 0 && down.departure.dy > 0)
    #expect(up.offset.height == -down.offset.height)
    #expect([up, straight, down].allSatisfy { $0.departure.dx > 0 })
    #expect(left.offset.width == -straight.offset.width)
    #expect(left.rotation == -straight.rotation && left.departure.dx < 0)
    #expect(up.moved(.zero, on: 1).departure == .zero)
    #expect(down.moved(CGSize(width: 63, height: 50), on: 1).departure == .zero)
    #expect(left.moved(CGSize(width: -100, height: 0), on: 2).offset == .zero)
    #expect(SeerReviewSwipe.cancelled.departure == .zero)
}

@Test func seerPaperResistanceIsContinuousAndBoundedBeyondTheGradeThreshold() {
    func travel(_ x: CGFloat) -> CGFloat {
        SeerReviewSwipe.idle.moved(CGSize(width: x, height: 0), on: 1).offset.width
    }
    #expect(travel(SeerReviewSwipe.threshold) == SeerReviewSwipe.threshold)
    #expect(travel(88) == 88)
    #expect(abs((travel(88.1) - travel(88)) - (travel(88) - travel(87.9))) < 0.001)
    var previous: CGFloat = 88
    for x in 89...500 {
        let next = travel(CGFloat(x))
        #expect(next > previous && next <= previous + 1)
        #expect(next < 132 && travel(CGFloat(-x)) == -next)
        previous = next
    }
}
