import Testing
import Foundation
@testable import PulseCore

@Suite struct FormattersTests {
    @Test func past() {
        let n = now0
        #expect(Fmt.past(n.addingTimeInterval(-9), now: n) == "just now")
        #expect(Fmt.past(n.addingTimeInterval(-10), now: n) == "10s ago")
        #expect(Fmt.past(n.addingTimeInterval(-59), now: n) == "59s ago")
        #expect(Fmt.past(n.addingTimeInterval(-60), now: n) == "1m ago")
        #expect(Fmt.past(n.addingTimeInterval(-3599), now: n) == "59m ago")
        #expect(Fmt.past(n.addingTimeInterval(-3 * 3600 - 5 * 60), now: n) == "3h 5m ago")
        #expect(Fmt.past(n.addingTimeInterval(-3 * 3600), now: n) == "3h ago")
        #expect(Fmt.past(n.addingTimeInterval(-86400), now: n) == "1d ago")
        #expect(Fmt.past(n.addingTimeInterval(-2 * 86400 - 100), now: n) == "2d ago")
    }
    @Test func future() {
        let cal = utcCal(); let loc = Locale(identifier: "en_GB"); let n = now0  // 14:13:20 UTC
        func f(_ s: TimeInterval) -> String { Fmt.future(n.addingTimeInterval(s), now: n, calendar: cal, locale: loc) }
        #expect(f(59) == "in <1m")
        #expect(f(60) == "in 1m")
        #expect(f(12 * 60) == "in 12m")
        #expect(f(2 * 3600 + 5 * 60) == "in 2h 5m")
        #expect(f(2 * 3600) == "in 2h")
        #expect(f(12 * 3600) == "in 12h")
        // 12h+ and tomorrow: 2026-09-22 07:00 UTC
        let tomorrow = Date(timeIntervalSince1970: T0 - 51200 + 86400 + 7 * 3600)
        #expect(Fmt.future(tomorrow, now: n, calendar: cal, locale: loc) == "tomorrow 07:00")
        let later = tomorrow.addingTimeInterval(3 * 86400)  // 2026-09-25 is a Friday
        #expect(Fmt.future(later, now: n, calendar: cal, locale: loc) == "Fri 07:00")
    }
    @Test func elapsed() {
        #expect(Fmt.elapsed(48) == "48s")
        #expect(Fmt.elapsed(252) == "4m 12s")
        #expect(Fmt.elapsed(3900) == "1h 05m")
        #expect(Fmt.elapsed(2 * 86400 + 3 * 3600 + 5) == "2d 3h")
    }
    @Test func money() {
        #expect(Fmt.money(0) == "$0.00")
        #expect(Fmt.money(0.004) == "<$0.01")
        #expect(Fmt.money(0.01) == "$0.01")
        #expect(Fmt.money(3.42) == "$3.42")
        #expect(Fmt.money(99.994) == "$99.99")
        #expect(Fmt.money(123.4) == "$123")
        #expect(Fmt.money(-1) == "$0.00")
        #expect(Fmt.money(.nan) == "$0.00")
    }
    @Test func tokens() {
        #expect(Fmt.tokens(950) == "950")
        #expect(Fmt.tokens(1200) == "1.2k")
        #expect(Fmt.tokens(84_000) == "84k")
        #expect(Fmt.tokens(3_400_000) == "3.4M")
    }
}

@Suite struct DateParsingTests {
    let ref = Date(timeIntervalSince1970: 1_790_000_000)
    @Test func variants() {
        #expect(parseFlexibleDate("2026-09-21T14:13:20Z") == ref)
        #expect(parseFlexibleDate("2026-09-21T19:43:20+05:30") == ref)
        #expect(parseFlexibleDate("2026-09-21T14:13:20.000Z") == ref)
        let micro = parseFlexibleDate("2026-09-21T14:13:20.123456+00:00")
        #expect(abs((micro?.timeIntervalSince(ref) ?? 99)) < 1)
        #expect(parseFlexibleDate("2026-09-21 14:13:20+00:00") == ref)
        #expect(parseFlexibleDate(1_790_000_000) == ref)
        #expect(parseFlexibleDate(1_790_000_000_000.0) == ref)
        #expect(parseFlexibleDate("1790000000") == ref)
    }
    @Test func naiveIsLocal() {
        let ny = TimeZone(identifier: "America/New_York")!
        // 10:13:20 EDT == 14:13:20 UTC
        #expect(parseFlexibleDate("2026-09-21T10:13:20", timeZone: ny) == ref)
        #expect(parseFlexibleDate("2026-09-21T10:13:20.654321", timeZone: ny) == ref.addingTimeInterval(0))
    }
    @Test func garbage() {
        #expect(parseFlexibleDate("hello") == nil)
        #expect(parseFlexibleDate("") == nil)
        #expect(parseFlexibleDate(nil) == nil)
        #expect(parseFlexibleDate(true) == nil)
        #expect(parseFlexibleDate(["a"]) == nil)
        #expect(parseFlexibleDate("2026-13-45T99:99:99") == nil)
    }
    @Test func fixtureFile() throws {
        let lines = try String(contentsOf: Fx.variant("iso_dates.txt"), encoding: .utf8).split(separator: "\n")
        #expect(lines.count == 4)
        for l in lines.prefix(2) { #expect(parseFlexibleDate(String(l)) == ref) }
    }
}

@Suite struct SanitizerTests {
    @Test func freeTextHidden() {
        #expect(Sanitizer.safeLabel("") == .thinking)
        #expect(Sanitizer.safeLabel("starting new turn") == .thinking)
        #expect(Sanitizer.safeLabel(nil) == .thinking)
        #expect(Sanitizer.safeLabel("web_search") == .tool("web_search"))
        #expect(Sanitizer.safeLabel("send message to Alice Smith about dinner tonight") == .tool("working"))
        #expect(Sanitizer.safeLabel("call +14155550123!") == .tool("working"))
        #expect(Sanitizer.safeLabel("a b c d e") == .tool("working"))
        #expect(Sanitizer.safeLabel(String(repeating: "x", count: 41)) == .tool("working"))
    }
    @Test func lines() {
        #expect(Sanitizer.safeLine("  hello   world \nsecond", max: 20) == "hello world")
        #expect(Sanitizer.safeLine("abcdefghij", max: 5) == "abcd…")
        #expect(Sanitizer.basename("/usr/bin/python3 secret.py --x") == "python3")
    }
}

@Suite struct CostAggregatorTests {
    func row(_ t: TimeInterval, _ c: Double, tok: Double = 0) -> SpendRow {
        SpendRow(startedAt: Date(timeIntervalSince1970: t), cost: c, tokens: TokenTotals(input: tok, output: tok, cacheRead: tok, cacheWrite: tok))
    }
    @Test func zeroFillNegativesAndNaN() {
        let cal = utcCal()
        let today0 = T0 - T0.truncatingRemainder(dividingBy: 86400)
        let s = CostAggregator.aggregate([row(today0 + 10, 1.5, tok: 10), row(today0 + 20, -3), row(today0 + 30, .nan),
                                          row(today0 - 86400 * 2 + 5, 2.0), row(today0 - 86400 * 6, 0.5)], now: now0, calendar: cal)
        #expect(s.days.count == 7)
        #expect(s.today == 1.5)
        #expect(s.days.last?.cost == 1.5)
        #expect(s.days[4].cost == 2.0)
        #expect(s.days[0].cost == 0.5)
        #expect(s.days[1].cost == 0 && s.days[2].cost == 0 && s.days[3].cost == 0 && s.days[5].cost == 0)
        #expect(s.todayTokens.input == 10 && s.todayTokens.cache == 20)
    }
    @Test func dstDay() {
        // New York fall-back 2026-11-01 (25h day). now = Nov 3 12:00 local.
        let cal = nyCal()
        let nowNY = cal.date(from: DateComponents(year: 2026, month: 11, day: 3, hour: 12))!
        let nov1Late = cal.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 23, minute: 30))!
        let nov2Early = cal.date(from: DateComponents(year: 2026, month: 11, day: 2, hour: 0, minute: 30))!
        let s = CostAggregator.aggregate([row(nov1Late.timeIntervalSince1970, 1), row(nov2Early.timeIntervalSince1970, 2)], now: nowNY, calendar: cal)
        #expect(s.days.count == 7)
        #expect(s.days[4].cost == 1)  // Nov 1
        #expect(s.days[5].cost == 2)  // Nov 2
        #expect(s.today == 0)
        #expect(Set(s.days.map(\.day)).count == 7)
    }
    @Test func fixtureTotals() throws {
        let dir = tempDir()
        let path = makeDB(sqlFile: Fx.root.appendingPathComponent("state.sql"), in: dir)
        let store = SessionStore(url: path)
        let cal = utcCal()
        let d = try #require(store.read(now: now0, calendar: cal).value)
        let s = CostAggregator.aggregate(d.spendRows, now: now0, calendar: cal)
        #expect(abs(s.today - 1.95) < 1e-9)           // act 0.6 + est 0.2 + 0.1 + 0.05 + 1.0
        #expect(abs(s.days[5].cost - 2.00) < 1e-9)     // actual beats estimated
        #expect(s.days[4].cost == 0)                   // all NULL
        #expect(abs(s.days[3].cost - 2.50) < 1e-9)
        #expect(abs(s.days[2].cost - 4.25) < 1e-9)     // negative ignored
        #expect(abs(s.days[0].cost - 1.00) < 1e-9)     // 0.75 est + 0.25 act
        #expect(abs(s.days[1].cost - 1.05) < 1e-9)
    }
}
