import Testing
import Foundation
@testable import PulseCore

@Suite struct Round21Tests {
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
}
