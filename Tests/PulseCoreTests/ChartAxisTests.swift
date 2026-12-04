import Testing
import Foundation
import CoreGraphics
@testable import PulseCore

private let en = Locale(identifier: "en_US")
private func norm(_ s: String?) -> String? { s?.replacingOccurrences(of: "\u{202F}", with: " ") }
private func at(_ cal: Calendar, _ d: Int, _ h: Int, _ m: Int = 0) -> Date {   // 2026-03-<d> h:m in the calendar's zone
    cal.date(from: DateComponents(year: 2026, month: 3, day: d, hour: h, minute: m))!
}
private func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

@Suite struct PercentAxisTests {
    @Test func gridlinesEvery25LabelsThinnedToFit() {
        let short = ChartAxis.percentTicks(plotHeight: 52)            // 13 pt per 25%: too tight, label every 50%
        #expect(short.map(\.fraction) == [0, 0.25, 0.5, 0.75, 1])
        #expect(short.map(\.label) == ["0%", nil, "50%", nil, "100%"])
        let tall = ChartAxis.percentTicks(plotHeight: 80)             // 20 pt per 25%: every label fits
        #expect(tall.compactMap(\.label) == ["0%", "25%", "50%", "75%", "100%"])
        let tiny = ChartAxis.percentTicks(plotHeight: 30)
        #expect(tiny.compactMap(\.label) == ["0%", "100%"])
    }
    @Test func percentLabel() {
        #expect(ChartAxis.percentLabel(0) == "0%" && ChartAxis.percentLabel(49.6) == "50%" && ChartAxis.percentLabel(100) == "100%")
    }
}

@Suite struct TimeAxisTests {
    @Test func weekWindowLabelsEachFullDay() {
        let cal = utcCal()
        // Reset Wed 11 Mar 13:00: the window starts Wed 4 Mar 13:00. Midnights 5...11 Mar; the two partial Wednesdays get no label.
        let dom = at(cal, 4, 13)...at(cal, 11, 13)
        let a = ChartAxis.timeAxis(domain: dom, calendar: cal, locale: en)
        #expect(a.ticks.count == 7)
        #expect(near(a.ticks[0], 11.0 / 168))
        #expect(a.labels.compactMap(\.label) == ["Thu", "Fri", "Sat", "Sun", "Mon", "Tue"])
        #expect(near(a.labels[0].fraction, 23.0 / 168))                // centred in Thursday (noon)
        #expect(a.labels.allSatisfy { $0.fraction > 0 && $0.fraction < 1 })
    }
    @Test func midnightResetGivesSevenDaysAndNoEdgeTicks() {
        let cal = utcCal()
        let a = ChartAxis.timeAxis(domain: at(cal, 4, 0)...at(cal, 11, 0), calendar: cal, locale: en)
        #expect(a.ticks.count == 6)                                     // the boundary midnights sit on the plot edges
        #expect(a.labels.compactMap(\.label) == ["Wed", "Thu", "Fri", "Sat", "Sun", "Mon", "Tue"])
    }
    @Test func weekAcrossDSTUsesLocalMidnights() {
        let cal = nyCal()                                               // US clocks change on Sun 8 Mar 2026
        let a = ChartAxis.timeAxis(domain: at(cal, 4, 13)...at(cal, 11, 13), calendar: cal, locale: en)
        #expect(a.labels.compactMap(\.label) == ["Thu", "Fri", "Sat", "Sun", "Mon", "Tue"])
        #expect(a.ticks.count == 7)
        #expect(zip(a.ticks, a.ticks.dropFirst()).allSatisfy { $0 < $1 })
    }
    @Test func weekAcrossMidnightDSTKeepsTicksOnMidnight() throws {
        // Chile starts DST at 00:00 on Sun 6 Sep 2026: that day's first instant is 01:00, so a naive "+1 day" from it
        // would leave every later tick (and label centre) an hour late.
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try #require(TimeZone(identifier: "America/Santiago"))
        func local(_ d: Int, _ h: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 9, day: d, hour: h))! }
        let lo = local(3, 12), hi = local(10, 12)
        let a = ChartAxis.timeAxis(domain: lo...hi, calendar: cal, locale: en)
        let span = hi.timeIntervalSince(lo)
        let dates = a.ticks.map { lo.addingTimeInterval($0 * span) }
        #expect(dates.count == 7)                                       // Sep 4 ... Sep 10
        for d in dates {
            let snapped = cal.startOfDay(for: d)
            #expect(abs(d.timeIntervalSince(snapped)) < 1, "tick \(d) is not a local midnight")
        }
        #expect(dates.dropFirst(3).allSatisfy { cal.component(.hour, from: $0) == 0 })   // after the change: true 00:00
        #expect(a.labels.compactMap(\.label) == ["Fri", "Sat", "Sun", "Mon", "Tue", "Wed"])
    }
    @Test func windowBetweenTwoAndSevenDays() {
        let cal = utcCal()
        let a = ChartAxis.timeAxis(domain: at(cal, 4, 6)...at(cal, 7, 6), calendar: cal, locale: en)   // 3 days
        #expect(a.ticks.count == 3)                                      // midnights of the 5th, 6th and 7th
        #expect(a.labels.compactMap(\.label) == ["Thu", "Fri"])           // only the two full days are labelled
        #expect(zip(a.ticks, a.ticks.dropFirst()).allSatisfy { $0 < $1 })
    }
    @Test func sessionWindowUsesHourTicks() {
        let cal = utcCal()
        let a = ChartAxis.timeAxis(domain: at(cal, 4, 10, 23)...at(cal, 4, 15, 23), calendar: cal, locale: en)
        #expect(a.ticks.count == 5)
        #expect(a.labels.map { norm($0.label) } == ["11 AM", "12 PM", "1 PM", "2 PM", "3 PM"])
        #expect(near(a.labels[0].fraction, 37.0 / 300))
        #expect(a.ticks == a.labels.map(\.fraction))
    }
    @Test func longerHourWindowThinsToSixOrFewer() {
        let cal = utcCal()
        let a = ChartAxis.timeAxis(domain: at(cal, 4, 0, 30)...at(cal, 4, 23, 30), calendar: cal, locale: en)
        #expect(a.labels.count <= 6 && a.labels.count >= 4)
    }
    @Test func emptyDomain() {
        let d = Date(timeIntervalSince1970: T0)
        #expect(ChartAxis.timeAxis(domain: d...d) == TimeAxis())
    }
}

@Suite struct ChartLayoutTests {
    @Test func clampKeepsLabelsInside() {
        #expect(ChartAxis.clampCenter(2, width: 20, plotWidth: 200) == 10)
        #expect(ChartAxis.clampCenter(199, width: 20, plotWidth: 200) == 190)
        #expect(ChartAxis.clampCenter(100, width: 20, plotWidth: 200) == 100)
        #expect(ChartAxis.clampCenter(5, width: 300, plotWidth: 200) == 100)   // wider than the plot: centred
    }
    @Test func calloutAboveUnlessNoRoomAndNeverClipped() {
        let plot = CGSize(width: 260, height: 60), size = CGSize(width: 30, height: 15)
        // Mid plot: above the dot.
        let mid = ChartAxis.calloutCenter(point: CGPoint(x: 130, y: 40), size: size, plot: plot)
        #expect(mid == CGPoint(x: 130, y: 40 - 9 - 7.5))
        // Near 100%: no room above, so below.
        let top = ChartAxis.calloutCenter(point: CGPoint(x: 130, y: 4), size: size, plot: plot)
        #expect(top.y == 4 + 9 + 7.5)
        // At the right edge (end of the window): pulled inside.
        let right = ChartAxis.calloutCenter(point: CGPoint(x: 260, y: 40), size: size, plot: plot)
        #expect(right.x == 245)
        // At the left edge (start of the window).
        #expect(ChartAxis.calloutCenter(point: CGPoint(x: 0, y: 40), size: size, plot: plot).x == 15)
        // Every case stays inside the plot.
        for p in [CGPoint(x: 0, y: 0), CGPoint(x: 260, y: 60), CGPoint(x: 260, y: 0), CGPoint(x: 0, y: 60)] {
            let c = ChartAxis.calloutCenter(point: p, size: size, plot: plot)
            #expect(c.x - 15 >= 0 && c.x + 15 <= 260 && c.y - 7.5 >= 0 && c.y + 7.5 <= 60)
        }
    }
    @Test func fitLabelsSkipsOverlaps() {
        let placed = ChartAxis.fitLabels(centers: [0, 10, 50, 100], widths: [20, 20, 20, 20], plotWidth: 100)
        #expect(placed == [PlacedLabel(index: 0, x: 10), PlacedLabel(index: 2, x: 50), PlacedLabel(index: 3, x: 90)])
        #expect(ChartAxis.fitLabels(centers: [], widths: [], plotWidth: 100).isEmpty)
    }
    @Test func fitLabelsOnPlotNarrowerThanALabel() {
        // Every label is centred (clampCenter), so they all collide and only the first is drawn.
        let placed = ChartAxis.fitLabels(centers: [0, 10, 30], widths: [40, 40, 40], plotWidth: 30)
        #expect(placed == [PlacedLabel(index: 0, x: 15)])
    }
    @Test func moneyTickEdgesRoundBeforeCheckingThresholds() {
        #expect(ChartAxis.moneyTick(999.6) == "$1k" && ChartAxis.moneyTick(999.4) == "$999")
        #expect(ChartAxis.moneyTick(9.96) == "$10" && ChartAxis.moneyTick(9.94) == "$9.9")   // 9.95 itself is stored just below
        #expect(ChartAxis.moneyTick(0.999) == "$1" && ChartAxis.moneyTick(0.994) == "$0.99")
        #expect(ChartAxis.moneyTick(1999.9) == "$2k" && ChartAxis.moneyTick(.infinity) == "$0")
    }
    @Test func moneyTicks() {
        #expect(ChartAxis.moneyTick(0) == "$0" && ChartAxis.moneyTick(-1) == "$0" && ChartAxis.moneyTick(.nan) == "$0")
        #expect(ChartAxis.moneyTick(8) == "$8" && ChartAxis.moneyTick(12.4) == "$12" && ChartAxis.moneyTick(9.96) == "$10")
        #expect(ChartAxis.moneyTick(1.5) == "$1.5" && ChartAxis.moneyTick(1) == "$1" && ChartAxis.moneyTick(0.4) == "$0.40")
        #expect(ChartAxis.moneyTick(1234) == "$1.2k" && ChartAxis.moneyTick(2000) == "$2k")
    }
}

@Suite struct PaceStatusTests {
    @Test func toleranceBand() {
        #expect(PaceStatus.of(used: 42, pace: 30) == .above)
        #expect(PaceStatus.of(used: 31.5, pace: 30) == .on)
        #expect(PaceStatus.of(used: 28.5, pace: 30) == .on)
        #expect(PaceStatus.of(used: 20, pace: 30) == .below)
        #expect(PaceStatus.of(used: .nan, pace: 30) == .on)
    }
    @Test func accessibilityStatesPercentPaceAndReset() {
        let cal = utcCal()
        let w = PlanWindow(id: "week", label: "Week", usedPercent: 42, resetsAt: now0.addingTimeInterval(4 * 86_400), period: 604_800)
        let s = PlanText.chartAccessibility(w, pace: 30.2, status: .above, now: now0, calendar: cal, locale: en)
        #expect(norm(s) == "Week: 42% used, 30% of the week elapsed, above pace, resets Fri 2:13 PM")
        // A reset in the past is not announced.
        var old = w; old.resetsAt = now0.addingTimeInterval(-60)
        #expect(PlanText.chartAccessibility(old, pace: 100, status: .below, now: now0) == "Week: 42% used, 100% of the week elapsed, below pace")
        #expect(!PlanText.chartTooltip.contains("\u{2014}"))
        #expect(PlanText.chartTooltip.contains("above pace or at 80%"))
    }
    @Test func sessionWindowAccessibilityNamesTheSessionAndReset() {
        let cal = utcCal()
        let w = PlanWindow(id: "session", label: "Session", usedPercent: 41, resetsAt: now0.addingTimeInterval(3 * 3600 + 20 * 60), period: 18_000)
        let s = PlanText.chartAccessibility(w, pace: 33.4, status: .on, now: now0, calendar: cal, locale: en)
        #expect(s == "Session: 41% used, 33% of the session elapsed, on pace, resets in 3h 20m")
    }
    @Test func staleReadingQuotesPaceAtTheReadingsOwnTime() {
        // The reading is 6 hours old. Status and the "elapsed" figure must come from the same clock (the reading's), or the
        // label could say "30% used, 34% elapsed, above pace".
        let cal = utcCal()
        let resets = now0.addingTimeInterval(4 * 86_400)
        let w = PlanWindow(id: "week", label: "Week", usedPercent: 30, resetsAt: resets, period: 604_800)
        let dom = PlanChart.domain(w)!
        let readingT = now0.addingTimeInterval(-6 * 3600)
        let paceThen = PlanChart.pace(at: readingT, domain: dom), paceNow = PlanChart.pace(at: now0, domain: dom)
        #expect(paceNow > paceThen + 3)                                   // the two clocks really differ here
        let status = PaceStatus.of(used: 30, pace: paceThen)
        let s = PlanText.chartAccessibility(w, pace: paceThen, status: status, now: now0, calendar: cal, locale: en)
        #expect(s.hasPrefix("Week: 30% used, \(Int(paceThen.rounded()))% of the week elapsed, \(status.phrase)"))
        // Using the later clock for the percentage would have produced a different number than the one the status came from.
        #expect(Int(paceThen.rounded()) != Int(paceNow.rounded()))
    }
}

@Suite struct SettingsLogicTests {
    @Test func budgetStepsWholeDollarsWithinRange() {
        #expect(SettingsLogic.stepBudget(8, up: true) == 9)
        #expect(SettingsLogic.stepBudget(8, up: false) == 7)
        #expect(SettingsLogic.stepBudget(8.5, up: true) == 9)          // a fractional saved value snaps to whole dollars
        #expect(SettingsLogic.stepBudget(8.5, up: false) == 8)
        #expect(SettingsLogic.stepBudget(500, up: true) == 500)
        #expect(SettingsLogic.stepBudget(1, up: false) == 1)
        #expect(SettingsLogic.stepBudget(900, up: false) == 500)
        #expect(SettingsLogic.stepBudget(.nan, up: true) == 2)
    }
    @Test func limitsDisableTheButtons() {
        #expect(!SettingsLogic.canStep(1, up: false) && SettingsLogic.canStep(1, up: true))
        #expect(!SettingsLogic.canStep(500, up: true) && SettingsLogic.canStep(500, up: false))
        #expect(SettingsLogic.budgetRange == 1...500)
    }
    @Test func settingsPreviewFlag() {
        #expect(PreviewFlags.parse(["--settings"]).settings)
        #expect(!PreviewFlags.parse(["--toast"]).settings)
    }
}
