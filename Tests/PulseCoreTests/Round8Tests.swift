import Testing
import Foundation
@testable import PulseCore

private let cal = utcCal()
private func day(_ d: Int, _ h: Int = 12, _ m: Int = 0) -> Date {   // 2026-03-<d> h:m UTC
    cal.date(from: DateComponents(year: 2026, month: 3, day: d, hour: h, minute: m))!
}
private func sc(_ id: String, _ started: Date, _ cost: Double) -> SessionCost { SessionCost(id: id, startedAt: started, cost: cost) }
private func step(_ st: SpendLedgerState, _ rows: [SessionCost], _ now: Date) -> SpendLedgerState {
    SpendLedger.update(st, sessions: rows, now: now, calendar: cal)
}
private func spendOf(_ st: SpendLedgerState, _ now: Date) -> Spend {
    SpendLedger.spend(st, now: now, calendar: cal)
}
private func today(_ st: SpendLedgerState, _ now: Date) -> Double { spendOf(st, now).today }
private func approx(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

@Suite struct SpendLedgerTests {
    @Test func midnightSpanningSessionKeepsGrowingIntoToday() {
        // A WhatsApp session started on the 9th keeps accumulating cost after midnight.
        let wa = day(9, 20)
        var st = step(SpendLedgerState(), [sc("wa", wa, 2.0)], day(9, 21))
        #expect(approx(today(st, day(9, 21)), 2.0))                    // started today: counted fully
        st = step(st, [sc("wa", wa, 2.5)], day(9, 23, 59))
        st = step(st, [sc("wa", wa, 2.6)], day(10, 0, 5))              // sample straddling midnight belongs to the old day
        #expect(approx(today(st, day(10, 0, 5)), 0))                   // new day starts at 0
        st = step(st, [sc("wa", wa, 3.1)], day(10, 9))
        #expect(approx(today(st, day(10, 9)), 0.5))                    // only the growth since midnight
        let days = spendOf(st, day(10, 9)).days
        #expect(approx(days[days.count - 2].cost, 2.6))                // the 9th keeps what it earned
    }

    @Test func rolloverWhileRunningStartsNewDayAtZero() {
        var st = step(SpendLedgerState(), [sc("a", day(9, 8), 1.0)], day(9, 8, 5))
        st = step(st, [sc("a", day(9, 8), 1.4)], day(9, 23, 59))
        st = step(st, [sc("a", day(9, 8), 1.4)], day(10, 0, 1))
        #expect(approx(today(st, day(10, 0, 1)), 0))
        #expect(st.dayKey == "2026-03-10")
        #expect(st.partialSince == nil)
        st = step(st, [sc("a", day(9, 8), 1.7), sc("b", day(10, 0, 30), 0.2)], day(10, 1))
        #expect(approx(today(st, day(10, 1)), 0.3 + 0.2))
    }

    @Test func launchedMidDayCountsStartedTodayFullyAndOldSessionsOnlyFromNow() {
        let rows = [sc("old", day(8, 10), 5.0), sc("new", day(10, 7), 1.5)]
        var st = step(SpendLedgerState(), rows, day(10, 12, 4))
        #expect(approx(today(st, day(10, 12, 4)), 1.5))                // the old session's 5.0 is not today's
        #expect(spendOf(st, day(10, 12, 4)).partialSince == day(10, 12, 4))
        st = step(st, [sc("old", day(8, 10), 5.25), sc("new", day(10, 7), 1.5)], day(10, 12, 10))
        #expect(approx(today(st, day(10, 12, 10)), 1.75))
        let days = spendOf(st, day(10, 12, 10)).days                   // earlier days fall back to started_at attribution
        #expect(days.count == 7)
        #expect(approx(days[days.count - 3].cost, 5.0))                // the 8th
    }

    @Test func noPartialMarkWhenNothingOldWasMissed() {
        let st = step(SpendLedgerState(), [sc("new", day(10, 7), 1.5)], day(10, 12))
        #expect(st.partialSince == nil)
        #expect(spendOf(st, day(10, 12)).partialSince == nil)
        #expect(approx(today(st, day(10, 12)), 1.5))
    }

    @Test func partialMarkOnlyAppliesToItsOwnDay() {
        let st = step(SpendLedgerState(), [sc("old", day(8, 10), 5.0)], day(10, 12))
        #expect(spendOf(st, day(10, 13)).partialSince != nil)
        #expect(spendOf(st, day(11, 1)).partialSince == nil)
    }

    @Test func decreasingTotalsNeverGoNegative() {
        var st = step(SpendLedgerState(), [sc("a", day(10, 6), 4.0)], day(10, 8))
        st = step(st, [sc("a", day(10, 6), 1.0)], day(10, 9))          // db rotated / cost reset
        #expect(approx(today(st, day(10, 9)), 4.0))                    // never reduced, never negative
        st = step(st, [sc("a", day(10, 6), 1.5)], day(10, 10))
        #expect(approx(today(st, day(10, 10)), 4.5))
        #expect(st.days.values.allSatisfy { $0 >= 0 })
    }

    @Test func prunedSessionsAreIgnored() {
        var st = step(SpendLedgerState(), [sc("a", day(10, 6), 2.0), sc("b", day(10, 7), 3.0)], day(10, 8))
        st = step(st, [sc("b", day(10, 7), 3.0)], day(10, 9))          // "a" pruned from the db
        #expect(approx(today(st, day(10, 9)), 5.0))
        st = step(st, [sc("b", day(10, 7), 3.5)], day(10, 10))
        #expect(approx(today(st, day(10, 10)), 5.5))
        #expect(approx(st.lastTotal, 3.5))
    }

    @Test func nonFiniteAndNegativeCostsAreZero() {
        let st = step(SpendLedgerState(), [sc("a", day(10, 6), .nan), sc("b", day(10, 6), -3), sc("c", day(10, 6), .infinity)], day(10, 8))
        #expect(approx(today(st, day(10, 8)), 0))
    }

    @Test func sessionStartedWhileAppWasOffCountsOnItsDay() {
        var st = step(SpendLedgerState(), [sc("a", day(8, 6), 1.0)], day(8, 8))
        st = step(st, [sc("a", day(8, 6), 1.0), sc("n", day(9, 10), 2.0)], day(10, 9))   // app off for two days
        let days = spendOf(st, day(10, 9)).days
        #expect(approx(days[days.count - 2].cost, 2.0))                // the 9th
        #expect(st.partialSince == day(10, 9).timeIntervalSince1970)   // a gap across midnight is flagged
    }

    @Test func stateStaysBounded() {
        var st = SpendLedgerState()
        for d in 1...28 { st = step(st, [sc("s\(d)", day(d, 3), 1)], day(d, 4)) }
        #expect(st.sessions.count <= SpendLedger.keepDays + 2)
        #expect(st.days.count <= SpendLedger.keepDays + 2)
    }

    @Test func hashDoesNotContainTheID() {
        let h = SpendLedger.hashID("20260310_093000_abcdef")
        #expect(h.count <= 12 && !h.contains("2026"))
        #expect(h == SpendLedger.hashID("20260310_093000_abcdef"))
    }
}

@Suite struct SpendHistoryStoreTests {
    @Test func roundTripMode0600AndNoStrayFiles() throws {
        let dir = tempDir().appendingPathComponent("SarathiPulse")
        let store = SpendHistoryStore(url: dir.appendingPathComponent("spend.json"))
        let st = step(SpendLedgerState(), [sc("secret-session-id", day(10, 6), 2.0)], day(10, 8))
        #expect(store.save(st))
        let attrs = try FileManager.default.attributesOfItem(atPath: store.url.path)
        #expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        #expect(store.load() == st)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["spend.json"])
        let text = try String(contentsOf: store.url, encoding: .utf8)
        #expect(!text.contains("secret-session-id"))                   // raw session id is never stored
    }

    @Test func corruptOrMissingFileStartsFresh() {
        let url = tempDir().appendingPathComponent("spend.json")
        #expect(SpendHistoryStore(url: url).load() == SpendLedgerState())
        write("{ not json", to: url)
        #expect(SpendHistoryStore(url: url).load() == SpendLedgerState())
        write("{\"version\":99}", to: url)
        #expect(SpendHistoryStore(url: url).load() == SpendLedgerState())
        write("{\"version\":1,\"days\":{\"2026-03-10\":\"x\"}}", to: url)
        #expect(SpendHistoryStore(url: url).load() == SpendLedgerState())
    }

    @Test func loaderPersistsAndARestartAddsNothing() async {
        let url = tempDir().appendingPathComponent("hist/spend.json")
        let paths = HermesPaths(root: Fx.root)
        let l1 = SnapshotLoader(paths: paths, calendar: cal, ps: { "" }, cwd: { _ in nil }, spendHistory: SpendHistoryStore(url: url))
        let a = await l1.load(now: now0)
        let l2 = SnapshotLoader(paths: paths, calendar: cal, ps: { "" }, cwd: { _ in nil }, spendHistory: SpendHistoryStore(url: url))
        let b = await l2.load(now: now0.addingTimeInterval(60))
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(b.spend.today == a.spend.today)                        // same db: a restart adds nothing
    }
}

@Suite struct SpendPresentationTests {
    @Test func budgetOnShowsSuffixAndLevels() {
        let p = SpendPresentation.make(today: 3.5, budget: 8, showBudget: true)
        #expect(p.amount == "$3.50" && p.budgetSuffix == " / $8" && p.level == .normal && !p.overBudget)
        #expect(SpendPresentation.make(today: 8, budget: 8, showBudget: true).level == .amber)
        #expect(SpendPresentation.make(today: 10, budget: 8, showBudget: true).level == .red)
        #expect(SpendPresentation.make(today: 7.99, budget: 7.5, showBudget: true).budgetSuffix == " / $7.50")
    }

    @Test func budgetOffShowsOnlyAmountAndNeverAmber() {
        let p = SpendPresentation.make(today: 50, budget: 8, showBudget: false)
        #expect(p.amount == "$50.00" && p.budgetSuffix == nil && p.level == .normal && !p.overBudget)
    }

    @Test func tooltip() {
        let t = SpendPresentation.menuBarTooltip(partialSince: nil)
        #expect(t == "Sarathi's API spend today (chat, helpers, scheduled jobs). Claude Code builds are not included.")
        let p = SpendPresentation.menuBarTooltip(partialSince: day(10, 0, 4), calendar: cal, locale: Locale(identifier: "en_US"))
        #expect(p.replacingOccurrences(of: "\u{202F}", with: " ").hasSuffix("(counted since 12:04 AM)"))
    }
}

@Suite struct MenuBarStatusTests {
    private func spec(_ s: PulseState, gw: GatewayStatus = .up(uptime: 3600), today: Double = 1, budget: Double = 8, show: Bool = true, found: Bool = true) -> MenuBarIconSpec {
        MenuBarStatus.spec(state: s, hermesFound: found, gateway: gw, today: today, budget: budget, showBudget: show)
    }
    @Test func tones() {
        #expect(spec(.idle) == MenuBarIconSpec(shape: .idle, tone: .green))
        #expect(spec(.working).tone == .green)
        #expect(spec(.problem) == MenuBarIconSpec(shape: .problem, tone: .red))
        #expect(spec(.problem, today: 99).tone == .red)                  // red beats amber
        #expect(spec(.thinking, today: 8) == MenuBarIconSpec(shape: .thinking, tone: .amber))
        #expect(spec(.idle, gw: .up(uptime: 30)).tone == .amber)         // restarted 30 s ago
        #expect(spec(.idle, gw: .up(uptime: 61)).tone == .green)
        #expect(spec(.idle, gw: .up(uptime: nil)).tone == .green)
    }
    @Test func budgetOffRemovesOnlyTheOverBudgetAmber() {
        #expect(spec(.working, today: 100, show: false).tone == .green)
        #expect(spec(.working, gw: .up(uptime: 5), today: 100, show: false).tone == .amber)
    }
    @Test func hermesMissingIsPlainIdle() {
        #expect(spec(.problem, found: false) == MenuBarIconSpec(shape: .idle, tone: .green))
    }
}

@Suite struct PollPolicyTests {
    @Test func cadence() {
        #expect(PollPolicy.interval(panelOpen: false, live: false) == 5)
        #expect(PollPolicy.interval(panelOpen: false, live: true) == 2)
        #expect(PollPolicy.interval(panelOpen: true, live: false) == 1.5)
    }
}

@Suite struct SnapshotEqualityTests {
    @Test func unchangedReloadHasSameContentAndNewTime() async {
        let l = SnapshotLoader(paths: HermesPaths(root: Fx.root), calendar: cal, ps: { "" }, cwd: { _ in nil })
        let a = await l.load(now: now0)
        let b = await l.load(now: now0.addingTimeInterval(1))
        #expect(a.generatedAt != b.generatedAt)
        #expect(a.sameContent(as: b))
    }
}
