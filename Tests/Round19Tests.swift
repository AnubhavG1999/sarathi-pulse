import XCTest
@testable import PulseCore

final class Round19Tests: XCTestCase {
    func testElapsedParts() {
        let cases: [(TimeInterval, String, String)] = [
            (0, "", "0s"), (59, "", "59s"), (60, "1m ", "0s"),
            (3599, "59m ", "59s"), (3600, "1h 00m", ""), (90061, "1d 1h", ""),
        ]
        for (t, r, s) in cases {
            let p = Fmt.elapsedParts(t)
            XCTAssertEqual(p.rolling, r, "\(t)")
            XCTAssertEqual(p.seconds, s, "\(t)")
            XCTAssertEqual(p.rolling + p.seconds, Fmt.elapsed(t))
        }
    }
}
