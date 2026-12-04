import Testing
import Foundation
@testable import PulseCore

@Suite struct RollPolicyTests {
    @Test func rollsOnlyInsideWindow() {
        let t = Date(timeIntervalSince1970: 1000)
        #expect(RollPolicy.shouldRoll(openedAt: t, now: t, reduceMotion: false))
        #expect(RollPolicy.shouldRoll(openedAt: t, now: t.addingTimeInterval(89.9), reduceMotion: false))
        #expect(!RollPolicy.shouldRoll(openedAt: t, now: t.addingTimeInterval(90), reduceMotion: false))
        #expect(!RollPolicy.shouldRoll(openedAt: t, now: t.addingTimeInterval(600), reduceMotion: false))
    }
    @Test func neverRollsWhenClosedOrReduced() {
        let t = Date()
        #expect(!RollPolicy.shouldRoll(openedAt: nil, now: t, reduceMotion: false))
        #expect(!RollPolicy.shouldRoll(openedAt: t, now: t, reduceMotion: true))
        #expect(!RollPolicy.shouldRoll(openedAt: t.addingTimeInterval(5), now: t, reduceMotion: false))
    }
}
