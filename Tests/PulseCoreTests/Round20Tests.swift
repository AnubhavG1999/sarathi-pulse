import Testing
import Foundation
@testable import PulseCore

@Suite struct Round20Tests {
    func chars(_ s: String) -> [Character] { Array(s) }
    @Test func split() {
        #expect(OdometerLogic.split("59s").digits == chars("59"))
        #expect(OdometerLogic.split("5s").suffix == "s")
    }
    @Test func changedPositions() {
        #expect(OdometerLogic.changedPositions(old: chars("59"), new: chars("00")) == [0, 1])
        #expect(OdometerLogic.changedPositions(old: chars("09"), new: chars("10")) == [0, 1])
        #expect(OdometerLogic.changedPositions(old: chars("5"), new: chars("6")) == [0])
        #expect(OdometerLogic.changedPositions(old: chars("11"), new: chars("12")) == [1])
        #expect(OdometerLogic.changedPositions(old: chars("9"), new: chars("10")).isEmpty)
        #expect(OdometerLogic.changedPositions(old: chars("7"), new: chars("7")).isEmpty)
    }
    @Test func width() {
        #expect(OdometerLogic.width(digitCount: 1, digitAdvance: 7, suffixWidth: 6) == 13)
        #expect(OdometerLogic.width(digitCount: 2, digitAdvance: 7, suffixWidth: 6) == 20)
    }
}
