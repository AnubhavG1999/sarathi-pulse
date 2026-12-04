import Testing
import Foundation
@testable import PulseCore

@Suite struct OdometerLogicTests {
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

@Suite struct ElapsedPartsTests {
    @Test func gapSplit() {
        let m = Fmt.elapsedParts(12 * 60 + 41)
        #expect(OdometerLogic.splitGap(m.rolling) == (text: "12m", gap: true))
        #expect(m.seconds == "41s")
        #expect(OdometerLogic.split(m.seconds).digits == Array("41"))
        #expect(OdometerLogic.split(m.seconds).suffix == "s")
        let u = Fmt.elapsedParts(5)
        #expect(OdometerLogic.splitGap(u.rolling) == (text: "", gap: false))
        #expect(u.seconds == "5s")
    }
    /// The rolling and seconds pieces always join back into `Fmt.elapsed`.
    @Test func piecesJoinToElapsed() {
        let cases: [(TimeInterval, String, String)] = [
            (0, "", "0s"), (59, "", "59s"), (60, "1m ", "0s"),
            (3599, "59m ", "59s"), (3600, "1h 00m", ""), (90061, "1d 1h", ""),
        ]
        for (t, r, s) in cases {
            let p = Fmt.elapsedParts(t)
            #expect(p.rolling == r, "\(t)")
            #expect(p.seconds == s, "\(t)")
            #expect(p.rolling + p.seconds == Fmt.elapsed(t))
        }
    }
}
