import Testing
import Foundation
@testable import PulseCore

private let cal = utcCal()
private func day(_ d: Int, _ h: Int = 12, _ m: Int = 0) -> Date {   // 2026-03-<d> h:m UTC
    cal.date(from: DateComponents(year: 2026, month: 3, day: d, hour: h, minute: m))!
}
private func sc(_ id: String, _ started: Date, _ cost: Double) -> SessionCost { SessionCost(id: id, startedAt: started, cost: cost) }
private func step(_ st: SpendLedgerState, _ rows: [SessionCost], _ now: Date, _ mode: LedgerMode) -> SpendLedgerState {
    SpendLedger.update(st, sessions: rows, now: now, calendar: cal, mode: mode)
}
private func approx(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

private func fetch(_ at: Date, _ windows: [(String, Double)], resets: Date? = nil) -> BillingFile {
    BillingFile(mode: .subscription, updatedAt: at, usageFetchedAt: at,
                windows: windows.map { PlanWindow(id: $0.0, label: $0.0, usedPercent: $0.1, resetsAt: resets, period: 604_800) })
}

@Suite struct LedgerV3Tests {
    /// Review item 7: a v2 history upgrades with every older day in the API bucket, so the API-key sparkline, today's API
    /// figure, the menu bar amount and the budget check are exactly what 1.0.0 showed.
    @Test func v2FileUpgradesWithAllHistoryInTheAPIBucket() throws {
        let sample = day(10, 9).timeIntervalSince1970
        let days = (4...10).map { "\"2026-03-\(String(format: "%02d", $0))\":\(Double($0) / 2)" }.joined(separator: ",")
        let json = "{\"version\":2,\"dayKey\":\"2026-03-10\",\"lastSampleAt\":\(sample),\"days\":{\(days)},\"sessions\":{\"\(SpendLedger.hashID("abc"))\":{\"c\":5,\"d\":\"2026-03-10\",\"t\":[1,2,3,4]}}}"
        let st = try JSONDecoder().decode(SpendLedgerState.self, from: Data(json.utf8))
        #expect(st.version == 3 && st.planHours.isEmpty)
        #expect(st.modeDays.count == 7 && st.modeDays.allSatisfy { k, v in v == [st.days[k]!, 0] })
        let s = SpendLedger.spend(st, now: day(10, 12), calendar: cal)
        #expect(approx(s.today, 5) && approx(s.apiToday, s.today) && s.planToday == 0)
        #expect(s.apiDays.map(\.cost) == s.days.map(\.cost) && s.days.map(\.cost) == [2, 2.5, 3, 3.5, 4, 4.5, 5])
        #expect(s.partialSince == nil)
        // On the API key the budget figure is unchanged by the upgrade.
        #expect(approx(BillingDeriver.budgetFigure(.apiKey(fallback: nil), spend: s), BillingDeriver.budgetFigure(.dollars, spend: s)))
        // Growth after the upgrade is split exactly.
        let next = step(st, [SessionCost(id: "abc", startedAt: day(10, 6), cost: 6.0)], day(10, 12), .plan)
        let n = SpendLedger.spend(next, now: day(10, 12), calendar: cal)
        #expect(approx(n.planToday, 1.0) && approx(n.apiToday, 5.0) && approx(n.today, 6.0))
    }

    @Test func v1FileUpgradesTheSameWay() throws {
        let json = "{\"version\":1,\"dayKey\":\"2026-03-10\",\"lastSampleAt\":5,\"days\":{\"2026-03-09\":1.25,\"2026-03-10\":2}}"
        let st = try JSONDecoder().decode(SpendLedgerState.self, from: Data(json.utf8))
        #expect(st.modeDays == ["2026-03-09": [1.25, 0], "2026-03-10": [2, 0]])
    }

    @Test func v3FileIsNotBackfilled() throws {
        let json = "{\"version\":3,\"lastSampleAt\":5,\"days\":{\"2026-03-10\":2},\"modeDays\":{\"2026-03-10\":[0.5,1.5]}}"
        let st = try JSONDecoder().decode(SpendLedgerState.self, from: Data(json.utf8))
        #expect(st.modeDays == ["2026-03-10": [0.5, 1.5]])
        let bare = try JSONDecoder().decode(SpendLedgerState.self, from: Data("{\"version\":3,\"days\":{\"2026-03-10\":2}}".utf8))
        #expect(bare.modeDays.isEmpty)
    }

    @Test func deltasGoToTheModeBucket() {
        var st = step(SpendLedgerState(), [sc("a", day(10, 6), 1.0)], day(10, 8), .plan)
        st = step(st, [sc("a", day(10, 6), 1.5), sc("b", day(10, 8, 30), 0.25)], day(10, 9), .plan)
        st = step(st, [sc("a", day(10, 6), 2.0), sc("b", day(10, 8, 30), 0.25)], day(10, 10), .api)
        let s = SpendLedger.spend(st, now: day(10, 10), calendar: cal)
        #expect(approx(s.planToday, 1.75) && approx(s.apiToday, 0.5))
        #expect(approx(s.today, s.planToday + s.apiToday))
        #expect(st.days.allSatisfy { k, v in approx(v, (st.modeDays[k] ?? [0, 0]).reduce(0, +)) })
    }

    @Test func modeSwitchMidDaySplitsAndRollsOver() {
        var st = step(SpendLedgerState(), [sc("a", day(10, 6), 2.0)], day(10, 7), .plan)
        st = step(st, [sc("a", day(10, 6), 3.0)], day(10, 15), .api)     // fell back to the API key at 15:00
        st = step(st, [sc("a", day(10, 6), 3.5)], day(10, 20), .plan)    // back on the plan
        var s = SpendLedger.spend(st, now: day(10, 20), calendar: cal)
        #expect(approx(s.planToday, 2.5) && approx(s.apiToday, 1.0) && approx(s.today, 3.5))
        st = step(st, [sc("a", day(10, 6), 3.75)], day(11, 9), .api)     // next day, sample straddling midnight belongs to the 10th
        s = SpendLedger.spend(st, now: day(11, 9), calendar: cal)
        #expect(s.apiToday == 0 && s.planToday == 0)
        #expect(approx(s.apiDays[s.apiDays.count - 2].cost, 1.25))
    }

    @Test func apiDaysCoverSevenDays() {
        var st = SpendLedgerState()
        for d in 1...9 { st = step(st, [sc("s\(d)", day(d, 3), Double(d))], day(d, 4), d % 2 == 0 ? .api : .plan) }
        let s = SpendLedger.spend(st, now: day(9, 5), calendar: cal)
        #expect(s.apiDays.count == 7 && s.apiDays.map(\.day) == s.days.map(\.day))
        #expect(s.apiDays.map(\.cost) == [0, 4, 0, 6, 0, 8, 0])
        #expect(s.days.map(\.cost) == [3, 4, 5, 6, 7, 8, 9])
    }

    @Test func modeDaysArePrunedLikeDays() {
        var st = SpendLedgerState()
        for d in 1...28 { st = step(st, [sc("s\(d)", day(d, 3), 1)], day(d, 4), .api) }
        #expect(st.modeDays.count <= SpendLedger.keepDays + 2)
        #expect(Set(st.modeDays.keys) == Set(st.days.keys))
    }

    @Test func recordPlanSamplesHourlyMaxima() {
        var st = SpendLedger.recordPlan(SpendLedgerState(), file: fetch(day(10, 9, 5), [("week", 30), ("session", 10)]), now: day(10, 9, 6), calendar: cal)
        #expect(st.planHours["week"] == [[day(10, 9).timeIntervalSince1970, 30]])
        let same = SpendLedger.recordPlan(st, file: fetch(day(10, 9, 5), [("week", 99)]), now: day(10, 9, 30), calendar: cal)
        #expect(same == st)                                                // unchanged fetched_at: no-op
        st = SpendLedger.recordPlan(st, file: fetch(day(10, 9, 20), [("week", 25)]), now: day(10, 9, 21), calendar: cal)
        #expect(st.planHours["week"]?.count == 1 && st.planHours["week"]?[0][1] == 30)   // keeps the hour's max
        st = SpendLedger.recordPlan(st, file: fetch(day(10, 9, 40), [("week", 33)]), now: day(10, 9, 41), calendar: cal)
        #expect(st.planHours["week"]?[0][1] == 33)
        st = SpendLedger.recordPlan(st, file: fetch(day(10, 10, 1), [("week", 34)]), now: day(10, 10, 2), calendar: cal)
        #expect(st.planHours["week"]?.count == 2 && st.planLastFetch == day(10, 10, 1).timeIntervalSince1970)
        #expect(SpendLedger.recordPlan(st, file: nil, now: day(10, 11), calendar: cal) == st)
    }

    @Test func recordPlanSkipsResetWindowsAndFutureFetches() {
        let reset = SpendLedger.recordPlan(SpendLedgerState(), file: fetch(day(10, 9), [("week", 80)], resets: day(10, 8)), now: day(10, 9), calendar: cal)
        #expect(reset.planHours.isEmpty && reset.planLastFetch != nil)
        let future = SpendLedger.recordPlan(SpendLedgerState(), file: fetch(day(10, 12), [("week", 80)]), now: day(10, 9), calendar: cal)
        #expect(future.planLastFetch == nil)
    }

    @Test func recordPlanPrunesAndCaps() {
        var st = SpendLedgerState()
        let t0 = day(1, 0)
        for h in 0..<250 {
            let at = t0.addingTimeInterval(Double(h) * 3600 + 60)
            st = SpendLedger.recordPlan(st, file: fetch(at, [("week", Double(h % 100))]), now: at, calendar: cal)
        }
        // Hourly samples over 8 days never exceed the 200 cap; the 8-day cut is what bounds them.
        let last = t0.addingTimeInterval(249 * 3600 + 60).timeIntervalSince1970
        #expect((st.planHours["week"]?.count ?? 0) <= SpendLedger.planMaxSamples)
        #expect(st.planHours["week"]?.first.map { $0[0] >= last - SpendLedger.planKeep } == true)
        #expect(st.planHours["week"]?.count == 192)
        let later = t0.addingTimeInterval(250 * 3600 + 9 * 86_400)
        st = SpendLedger.recordPlan(st, file: fetch(later, [("session", 5)]), now: later, calendar: cal)
        #expect(st.planHours["week"] == nil && st.planHours["session"]?.count == 1)          // older than 8 days: gone
        var many = SpendLedgerState()
        for i in 0..<12 {
            let at = t0.addingTimeInterval(Double(i) * 3600 + 60)
            many = SpendLedger.recordPlan(many, file: fetch(at, [("w\(i)", 1)]), now: at, calendar: cal)
        }
        #expect(many.planHours.count == SpendLedger.planMaxWindows && many.planHours["w11"] != nil && many.planHours["w0"] == nil)
    }

    @Test func saveLoadRoundTrip() throws {
        var st = step(SpendLedgerState(), [sc("a", day(10, 6), 1.0)], day(10, 8), .plan)
        st = SpendLedger.recordPlan(st, file: fetch(day(10, 8), [("week", 12.5)]), now: day(10, 8), calendar: cal)
        let store = SpendHistoryStore(url: tempDir().appendingPathComponent("spend.json"))
        #expect(store.save(st))
        #expect(store.load() == st)
        let text = try String(contentsOf: store.url, encoding: .utf8)
        #expect(text.contains("\"version\":3") && text.contains("planHours") && text.contains("modeDays"))
    }
}
