import Testing
@testable import Aero

struct PaneRingTests {
    @Test func negativeModuloAndSixStepsEachWay() {
        #expect(PaneRing(position: -1).pane == .result)
        #expect(PaneRing(position: -2).pane == .editor)
        #expect(PaneRing(position: -3).pane == .reference)
        for direction in [-1, 1] {
            var ring = PaneRing(position: 0)
            for step in 1...6 {
                ring.position += direction
                #expect(ring.pane.rawValue == AppRing.modulo(step * direction, count: 3))
            }
            #expect(ring.pane == .reference)
        }
    }

    @Test func shortestPathAndRecentering() {
        let ring = PaneRing(position: -3)
        #expect(ring.target(for: .result) == -4)
        #expect(ring.target(for: .editor) == -2)
        #expect(ring.target(for: .reference) == -3)
        for position in [-6001, -2, 0, 1, 5999, 6001] {
            let ring = PaneRing(position: position)
            #expect(PaneRing(position: ring.recentered()).pane == ring.pane)
            #expect((3000...3002).contains(ring.recentered()))
        }
    }

    @Test(arguments: [1, 2, 3]) func appRing(count: Int) {
        var ring = AppRing(count: count)
        #expect(ring.canSwipe == (count > 1))
        ring.move(-1)
        #expect(ring.index == (count == 1 ? 0 : count - 1))
        #expect(AppRing(count: count, position: ring.recentered()).index == ring.index)
        for destination in 0..<count {
            let target = ring.target(for: destination)
            #expect(AppRing(count: count, position: target).index == destination)
            #expect(abs(target - ring.position) <= count / 2)
        }
    }
}
