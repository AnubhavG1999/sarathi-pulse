import Testing
import Foundation
import SQLite3
@testable import PulseCore

private let cal = utcCal()
private let en = Locale(identifier: "en_US")
private func norm(_ s: String) -> String { s.replacingOccurrences(of: "\u{202F}", with: " ") }
private func iso(_ t: TimeInterval) -> String { ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: t)) }

/// Writes a billing JSON object (or raw text) to a temp file and reads it back.
private func parse(_ obj: Any) -> BillingFile? {
    let url = tempDir().appendingPathComponent("pulse_billing.json")
    if let s = obj as? String { write(s, to: url) }
    else { try? JSONSerialization.data(withJSONObject: obj).write(to: url) }
    return readBilling(url)
}

private func window(_ id: String, _ p: Any, resets: TimeInterval? = T0 + 3600, period: Double? = nil, label: String? = nil) -> [String: Any] {
    var w: [String: Any] = ["id": id, "used_percent": p]
    if let resets { w["resets_at"] = iso(resets) }
    if let period { w["period_seconds"] = period }
    if let label { w["label"] = label }
    return w
}

private func file(mode: String = "subscription", updated: Any = T0 - 60, fetched: Any? = T0 - 100, windows: [[String: Any]] = [],
                  extra: [String: Any] = [:]) -> [String: Any] {
    var d: [String: Any] = ["version": 1, "updated_at": updated, "mode": mode, "provider": "anthropic"]
    if let fetched { d["usage"] = ["fetched_at": fetched, "windows": windows] }
    for (k, v) in extra { d[k] = v }
    return d
}

private func pw(_ id: String, _ p: Double, period: TimeInterval? = 604_800, resets: TimeInterval? = T0 + 3600) -> PlanWindow {
    PlanWindow(id: id, label: BillingFile.defaultLabel(id), usedPercent: p, resetsAt: resets.map { Date(timeIntervalSince1970: $0) }, period: period)
}

private func planDisplay(_ ws: [PlanWindow]) -> BillingDisplay {
    let views = ws.map { PlanWindowView(window: $0) }
    return .plan(PlanView(windows: views, binding: BillingDeriver.binding(views), provider: "anthropic"))
}

@Suite struct BillingParsingTests {
    @Test func validSubscriptionFileParsesFully() throws {
        let f = try #require(readBilling(Fx.plan.appendingPathComponent("notes/pulse_billing.json")))
        #expect(f.mode == .subscription && f.provider == "anthropic" && f.label == "Claude subscription")
        #expect(f.updatedAt == Date(timeIntervalSince1970: T0 - 60) && f.fallback == nil)
        #expect(f.usageFetchedAt == Date(timeIntervalSince1970: T0 - 160))
        #expect(f.windows.map(\.id) == ["session", "week", "opus_week"])
        #expect(f.windows.map(\.usedPercent) == [41, 62, 30])
        #expect(f.windows[0].period == 18_000 && f.windows[1].period == 604_800)
        #expect(f.windows[1].resetsAt == Date(timeIntervalSince1970: T0 + 4 * 86_400))
    }

    @Test func versionAndRequiredFields() {
        #expect(readBilling(Fx.variant("billing_bad_version.json")) == nil)
        #expect(parse(file(extra: ["version": 2])) == nil)
        var noUpdated = file(); noUpdated.removeValue(forKey: "updated_at")
        #expect(parse(noUpdated) == nil)
        var noMode = file(); noMode.removeValue(forKey: "mode")
        #expect(parse(noMode) == nil)
    }

    @Test func unknownModeIsUnknownAndModeIsCaseInsensitive() {
        #expect(parse(file(mode: "team_plan"))?.mode == .unknown)
        #expect(parse(file(mode: "API_KEY"))?.mode == .apiKey)
        #expect(parse(file(mode: "unknown"))?.mode == .unknown)
    }

    @Test func labels() {
        #expect(readBilling(Fx.variant("billing_email_label.json"))?.label == nil)
        #expect(parse(file(extra: ["label": String(repeating: "a", count: 40)]))?.label == nil)
        #expect(parse(file(extra: ["label": "Max plan 20x"]))?.label == "Max plan 20x")
        #expect(parse(file(extra: ["label": "a<b>"]))?.label == nil)
        #expect(parse(file(extra: ["provider": "anthropic and a very long provider name"]))?.provider?.count == 24)
    }

    @Test func windowPercentages() {
        let f = parse(file(windows: [window("session", "NaN"), window("week", 140), window("opus_week", -3), window("sonnet_week", 0.5)]))
        #expect(f?.windows.map(\.id) == ["week", "opus_week", "sonnet_week"])
        #expect(f?.windows.map(\.usedPercent) == [100, 0, 0.5])   // no rescaling of values <= 1
    }

    @Test func windowIdsLimitsAndDefaults() {
        let bad = parse(file(windows: [window("Week", 1), window("we-ek", 1), window(String(repeating: "a", count: 25), 1), window("ok_1", 1)]))
        #expect(bad?.windows.map(\.id) == ["ok_1"])
        #expect(bad?.windows.first?.period == nil && bad?.windows.first?.label == "ok_1")   // unknown id: no period, id as label
        let many = parse(file(windows: (0..<9).map { window("w\($0)", Double($0)) }))
        #expect(many?.windows.count == 6)
        let labelled = parse(file(windows: [window("week", 5, label: "Weekly\nsecond line")]))
        #expect(labelled?.windows.first?.label == "Weekly")
        #expect(parse(file(windows: [window("opus_week", 5)]))?.windows.first?.label == "Opus week")
    }

    @Test func oversizeAndGarbledFilesAreIgnored() {
        #expect(readBilling(Fx.variant("billing_garbled.json")) == nil)
        #expect(parse("[1, 2, 3]") == nil)
        let big = file(extra: ["padding": String(repeating: "x", count: 70_000)])
        #expect(parse(big) == nil)
        #expect(readBilling(tempDir().appendingPathComponent("missing.json")) == nil)
    }

    @Test func datesInEpochSecondsMillisecondsAndISO() {
        let want = Date(timeIntervalSince1970: T0 - 60)
        #expect(parse(file(updated: T0 - 60))?.updatedAt == want)
        #expect(parse(file(updated: (T0 - 60) * 1000))?.updatedAt == want)
        #expect(parse(file(updated: iso(T0 - 60)))?.updatedAt == want)
        #expect(parse(file(updated: "2026-09-21T14:12:20+00:00"))?.updatedAt == want)
    }

    @Test func fallbackReasonAndActive() {
        let f = parse(file(mode: "api_key", extra: ["fallback": ["active": true, "since": T0 - 1800, "until": iso(T0 + 9000), "reason": "weird"]]))
        #expect(f?.fallback == FallbackInfo(since: Date(timeIntervalSince1970: T0 - 1800), until: Date(timeIntervalSince1970: T0 + 9000), reason: "other"))
        #expect(parse(file(mode: "api_key", extra: ["fallback": ["active": true, "reason": "seven_day"]]))?.fallback?.reason == "seven_day")
        #expect(parse(file(mode: "api_key", extra: ["fallback": ["active": false, "reason": "five_hour"]]))?.fallback == nil)
        #expect(parse(file(mode: "api_key", extra: ["fallback": NSNull()]))?.fallback == nil)
    }

    @Test func usageWithoutFetchedAtIsIgnored() {
        var d = file(windows: [window("week", 5)])
        d["usage"] = ["windows": [window("week", 5)]]
        let f = parse(d)
        #expect(f != nil && f?.usageFetchedAt == nil && f?.windows.isEmpty == true)
    }
}

@Suite struct BillingDisplayTests {
    private func f(age: TimeInterval = 60, mode: BillingFile.Mode = .subscription, fetchedAge: TimeInterval? = 100, windows: [PlanWindow] = [pw("week", 9)],
                   fallback: FallbackInfo? = nil) -> BillingFile {
        BillingFile(mode: mode, provider: "anthropic", updatedAt: now0.addingTimeInterval(-age), fallback: fallback,
                    usageFetchedAt: fetchedAge.map { now0.addingTimeInterval(-$0) }, windows: windows)
    }

    @Test func staleness() {
        #expect(BillingDeriver.display(f(age: 899), now: now0).isPlan)
        #expect(BillingDeriver.display(f(age: 901), now: now0) == .dollars)
        #expect(BillingDeriver.display(f(age: -119), now: now0).isPlan)
        #expect(BillingDeriver.display(f(age: -200), now: now0) == .dollars)
        #expect(BillingDeriver.display(nil, now: now0) == .dollars)
        #expect(BillingDeriver.display(f(mode: .unknown), now: now0) == .dollars)
        #expect(BillingDeriver.display(readBilling(Fx.variant("billing_stale.json")), now: now0) == .dollars)
    }

    @Test func windowAges() {
        guard case .plan(let live) = BillingDeriver.display(f(fetchedAge: 1799), now: now0) else { Issue.record("not plan"); return }
        #expect(live.windows.count == 1 && !live.windows[0].dimmed && live.windows[0].ageText == nil)
        guard case .plan(let dated) = BillingDeriver.display(f(fetchedAge: 1801), now: now0) else { Issue.record("not plan"); return }
        #expect(dated.windows[0].dimmed && dated.windows[0].ageText == "30m ago")
        #expect(dated.binding?.id == "week")                             // dimmed windows still count
        guard case .plan(let hidden) = BillingDeriver.display(f(fetchedAge: 21_601), now: now0) else { Issue.record("not plan"); return }
        #expect(hidden.windows.isEmpty && hidden.binding == nil)
        #expect(BillingDeriver.freshness(fetchedAt: nil, now: now0) == .hidden)
    }

    @Test func resetWindowIsFlaggedAndNeverBinding() throws {
        let file = try #require(readBilling(Fx.variant("billing_reset_window.json")))
        guard case .plan(let p) = BillingDeriver.display(file, now: now0) else { Issue.record("not plan"); return }
        #expect(p.windows.map(\.reset) == [true, false])
        #expect(p.binding?.id == "week")                                 // 97% session already reset
    }

    @Test func apiKeyModes() {
        #expect(BillingDeriver.display(f(mode: .apiKey), now: now0) == .apiKey(fallback: nil))
        let fb = FallbackInfo(since: now0, until: now0.addingTimeInterval(9000), reason: "five_hour")
        #expect(BillingDeriver.display(f(mode: .apiKey, fallback: fb), now: now0) == .apiKey(fallback: fb))
        #expect(BillingDeriver.display(f(mode: .subscription, fallback: fb), now: now0).fallback == nil)
    }

    @Test func subscriptionWithoutWindows() {
        guard case .plan(let p) = BillingDeriver.display(f(fetchedAge: nil, windows: []), now: now0) else { Issue.record("not plan"); return }
        #expect(p.windows.isEmpty && p.binding == nil)
    }

    @Test func ledgerModeAndBudgetFigure() {
        var s = Spend.empty; s.today = 5; s.apiToday = 2
        #expect(BillingDeriver.ledgerMode(.dollars) == .api && BillingDeriver.ledgerMode(.apiKey(fallback: nil)) == .api)
        #expect(BillingDeriver.ledgerMode(planDisplay([])) == .plan)
        #expect(BillingDeriver.budgetFigure(.dollars, spend: s) == 5)
        #expect(BillingDeriver.budgetFigure(.apiKey(fallback: nil), spend: s) == 2)
        #expect(BillingDeriver.budgetFigure(planDisplay([]), spend: s) == 0)
    }

    /// Review item 8: a subscription file that only just went stale keeps spend in the plan bucket for an hour.
    @Test func attributionHoldsThePlanBucketBrieflyAfterAFileGoesStale() {
        func at(_ age: TimeInterval, _ mode: BillingFile.Mode) -> LedgerMode {
            BillingDeriver.attributionMode(BillingFile(mode: mode, updatedAt: now0.addingTimeInterval(-age)), now: now0)
        }
        #expect(BillingDeriver.attributionMode(nil, now: now0) == .api)
        #expect(at(60, .subscription) == .plan && at(60, .apiKey) == .api && at(60, .unknown) == .api)
        #expect(at(901, .subscription) == .plan && at(900 + 3600, .subscription) == .plan)   // stale, display is dollars
        #expect(BillingDeriver.display(BillingFile(mode: .subscription, updatedAt: now0.addingTimeInterval(-901)), now: now0) == .dollars)
        #expect(at(900 + 3601, .subscription) == .api)                                          // after the hold: 1.0.0
        #expect(at(901, .apiKey) == .api && at(901, .unknown) == .api)
        #expect(at(-3600, .subscription) == .api)                                               // far-future stamp: not trusted
    }

    /// Review item 14: `mode: unknown` does not count as having seen plan usage.
    @Test func unknownModeDoesNotCountAsSeen() {
        #expect(!BillingDeriver.countsAsSeen(f(mode: .unknown), now: now0))
        #expect(BillingDeriver.countsAsSeen(f(mode: .subscription), now: now0) && BillingDeriver.countsAsSeen(f(mode: .apiKey), now: now0))
        #expect(!BillingDeriver.countsAsSeen(BillingFile(mode: .subscription, updatedAt: now0.addingTimeInterval(-901)), now: now0))
    }
}

@Suite struct BindingWindowTests {
    private func bind(_ ws: [PlanWindowView]) -> String? { BillingDeriver.binding(ws)?.id }
    @Test func highestPercentageWins() {
        #expect(bind([PlanWindowView(window: pw("session", 41, period: 18_000)), PlanWindowView(window: pw("week", 62))]) == "week")
    }
    @Test func tieGoesToShorterPeriod() {
        #expect(bind([PlanWindowView(window: pw("week", 50)), PlanWindowView(window: pw("session", 50, period: 18_000))]) == "session")
        #expect(bind([PlanWindowView(window: pw("x", 50, period: nil)), PlanWindowView(window: pw("week", 50))]) == "week")
    }
    @Test func equalPeriodKeepsFileOrder() {
        #expect(bind([PlanWindowView(window: pw("opus_week", 50)), PlanWindowView(window: pw("week", 50))]) == "opus_week")
    }
    @Test func allResetIsNil() {
        #expect(bind([PlanWindowView(window: pw("week", 90), reset: true), PlanWindowView(window: pw("session", 80), reset: true)]) == nil)
        #expect(bind([]) == nil)
    }
}

@Suite struct PlanTextTests {
    @Test func menuBarPercent() {
        #expect(PlanText.menuBar(pw("week", 9)) == "9%")
        #expect(PlanText.menuBar(pw("week", 9.5)) == "10%")
        #expect(PlanText.menuBar(pw("week", 100)) == "100%")
        #expect(PlanText.accessibility(pw("week", 9)) == "9% of week")
        #expect(PlanText.headerAccessibility(pw("week", 9)) == "Plan usage 9% of week")       // review item 15
    }

    @Test func fallbackSummaryAndAPIOnlyTokenTooltip() {
        #expect(PlanText.fallbackSummary == "On API key")                                    // review item 10
        #expect(HealthText.spendTooltipAPIOnly.contains("all tokens"))                       // review item 13
        #expect(HealthText.spendTooltipAPIOnly.hasSuffix(HealthText.spendTooltip))
        #expect(![PlanText.fallbackSummary, HealthText.spendTooltipAPIOnly, PlanText.headerAccessibility(pw("week", 9))]
            .contains { $0.contains("\u{2014}") || $0.lowercased().contains("sarathi") })
    }

    @Test func shortNames() {
        #expect(BillingDeriver.shortName(pw("session", 1)) == "session")
        #expect(BillingDeriver.shortName(pw("week", 1)) == "week")
        #expect(BillingDeriver.shortName(pw("opus_week", 1)) == "Opus wk")
        #expect(BillingDeriver.shortName(pw("sonnet_week", 1)) == "Sonnet wk")
        #expect(BillingDeriver.shortName(PlanWindow(id: "team_month", label: "Team monthly pool", usedPercent: 1)) == "Team month")
        #expect(PlanText.headerSuffix(pw("week", 1)) == " week")
    }

    @Test func resetsAndFallbackLine() {
        // T0 is Monday 2026-09-21 14:13:20 UTC.
        #expect(norm(PlanText.resets(now0.addingTimeInterval(9000), now: now0, calendar: cal, locale: en)) == "resets in 2h 30m")
        #expect(norm(PlanText.resets(now0.addingTimeInterval(4 * 86_400), now: now0, calendar: cal, locale: en)) == "resets Fri 2:13 PM")
        #expect(norm(PlanText.resets(Date(timeIntervalSince1970: T0 - 51_200 + 86_400 * 1 + 46_800 - 3600), now: now0, calendar: cal, locale: en)).hasPrefix("resets "))
        let until = FallbackInfo(since: nil, until: Date(timeIntervalSince1970: T0 - (T0.truncatingRemainder(dividingBy: 86_400)) + 2 * 86_400 + 13 * 3600), reason: "seven_day")
        #expect(norm(PlanText.fallbackLine(until, now: now0, calendar: cal, locale: en)) == "On API key · plan limit until Wed 1 PM")
        let today = FallbackInfo(until: now0.addingTimeInterval(9000), reason: "five_hour")
        #expect(norm(PlanText.fallbackLine(today, now: now0, calendar: cal, locale: en)) == "On API key · plan limit until 4:43 PM")
        #expect(PlanText.fallbackLine(FallbackInfo(reason: "five_hour"), now: now0) == "On API key · plan limit reached")
        #expect(PlanText.fallbackLine(FallbackInfo(until: now0.addingTimeInterval(-5), reason: "five_hour"), now: now0) == "On API key · plan limit reached")
    }

    @Test func tooltipAndLines() {
        let views = [PlanWindowView(window: pw("week", 9, resets: T0 + 4 * 86_400)), PlanWindowView(window: pw("session", 41, period: 18_000, resets: T0 - 1), reset: true)]
        let p = PlanView(windows: views, binding: BillingDeriver.binding(views), provider: "anthropic")
        #expect(norm(PlanText.menuBarTooltip(p, now: now0, calendar: cal, locale: en))
                == "Claude plan: Week 9% (resets Fri 2:13 PM), Session reset. Percent of the most-used window.")
        var other = p; other.provider = "openai"
        #expect(PlanText.menuBarTooltip(other, now: now0, calendar: cal, locale: en).hasPrefix("Plan: "))
        #expect(PlanText.menuBarTooltip(PlanView(), now: now0) == "Plan: usage not reported yet.")
        #expect(PlanText.apiValueLine(1.914) == "API value today $1.91")
        #expect(PlanText.chartTip(pw("week", 9), pace: 28.4) == "Week: 9% used, 28% of the week elapsed")
    }

    @Test func toggleTitle() {
        #expect(PlanText.toggleTitle(billingPresent: false) == "Show spend in menu bar")
        #expect(PlanText.toggleTitle(billingPresent: true) == "Show spend or plan usage in menu bar")
    }

    @Test func noEmDashesInNewStrings() {
        let strings = [PlanText.sectionTitle, PlanText.notReported, PlanText.resetWaiting, PlanText.asOf("1m ago"), PlanText.chartTooltip,
                       PlanText.apiValueTooltip, PlanText.toggleTitle(billingPresent: true), PlanText.fallbackLine(FallbackInfo(), now: now0),
                       PlanText.paceLegend, PlanText.chartCaption(PlanWindow(id: "week", label: "Week", usedPercent: 1))]
        #expect(strings.allSatisfy { !$0.contains("\u{2014}") && !$0.lowercased().contains("sarathi") })
    }
}

@Suite struct MenuBarTextTests {
    private func spend(today: Double = 3.5, api: Double = 1.25, partial: Date? = nil) -> Spend {
        var s = Spend(days: [], today: today, todayTokens: TokenTotals(), partialSince: partial); s.apiToday = api; s.planToday = today - api; return s
    }

    @Test func dollarsIsTheOldBehaviour() {
        for (today, budget, show) in [(3.5, 8.0, true), (9.0, 8.0, true), (9.0, 8.0, false), (0.0, 8.0, true)] {
            let partial: Date? = today > 5 ? now0 : nil
            let t = MenuBarText.make(display: .dollars, spend: spend(today: today, partial: partial), budget: budget, showBudget: show, show: true,
                                     calendar: cal, locale: en)
            let p = SpendPresentation.make(today: today, budget: budget, showBudget: show)
            #expect(t.text == p.amount && t.amber == p.overBudget)
            #expect(t.tooltip == SpendPresentation.menuBarTooltip(partialSince: partial, calendar: cal, locale: en))
        }
    }

    @Test func apiKeyUsesAPISpendAndBudget() {
        let t = MenuBarText.make(display: .apiKey(fallback: nil), spend: spend(today: 20, api: 1.25), budget: 8, showBudget: true, show: true)
        #expect(t.text == "$1.25" && !t.amber)
        let over = MenuBarText.make(display: .apiKey(fallback: nil), spend: spend(today: 20, api: 9), budget: 8, showBudget: true, show: true)
        #expect(over.amber)
        let fb = MenuBarText.make(display: .apiKey(fallback: FallbackInfo(reason: "five_hour")), spend: spend(), budget: 8, showBudget: true, show: true, now: now0)
        #expect(fb.tooltip.hasPrefix("On API key · plan limit reached. Hermes API spend today"))
    }

    @Test func planShowsPercentAndAmberAtWarn() {
        let low = MenuBarText.make(display: planDisplay([pw("week", 79.4)]), spend: spend(), budget: 0.01, showBudget: true, show: true, now: now0)
        #expect(low.text == "79%" && !low.amber)                          // budget ignored on the plan
        let high = MenuBarText.make(display: planDisplay([pw("week", 80)]), spend: spend(), budget: 8, showBudget: true, show: true, now: now0)
        #expect(high.text == "80%" && high.amber && high.tooltip.hasPrefix("Claude plan: Week 80%"))
        let none = MenuBarText.make(display: planDisplay([]), spend: spend(), budget: 8, showBudget: true, show: true, now: now0)
        #expect(none.text == nil && !none.amber)
    }

    @Test func hiddenTextIsNil() {
        for d in [BillingDisplay.dollars, .apiKey(fallback: nil), planDisplay([pw("week", 95)])] {
            let t = MenuBarText.make(display: d, spend: spend(), budget: 8, showBudget: true, show: false)
            #expect(t.text == nil && !t.amber && t.tooltip.isEmpty)
        }
    }
}

@Suite struct BillingToneTests {
    private func tone(_ s: PulseState = .working, billing: BillingDisplay, today: Double = 1, gw: GatewayStatus = .up(uptime: 3600)) -> IconTone {
        MenuBarStatus.spec(state: s, hermesFound: true, gateway: gw, today: today, budget: 8, showBudget: true, billing: billing).tone
    }
    @Test func tones() {
        #expect(tone(billing: planDisplay([pw("week", 85)])) == .amber)
        #expect(tone(billing: planDisplay([pw("week", 50)])) == .green)
        #expect(tone(billing: planDisplay([pw("week", 100)])) == .amber)                 // 100% is amber, never red
        #expect(tone(billing: .apiKey(fallback: FallbackInfo(reason: "five_hour"))) == .amber)
        #expect(tone(billing: .apiKey(fallback: nil)) == .green)
        #expect(tone(billing: .apiKey(fallback: nil), today: 9) == .amber)
        #expect(tone(billing: planDisplay([pw("week", 10)]), today: 99) == .green)       // budget ignored on the plan
        #expect(tone(billing: planDisplay([pw("week", 10)]), gw: .up(uptime: 5)) == .amber)
        for b in [BillingDisplay.dollars, planDisplay([pw("week", 99)]), .apiKey(fallback: FallbackInfo())] {
            #expect(tone(.problem, billing: b) == .red)                                   // Problem stays red in every mode
        }
    }
}

@Suite struct BillingAccessibilityTests {
    @Test func values() {
        #expect(StatusAccessibility.value(word: "Working", spend: nil, hermesFound: true, plan: "9% of week") == "Working, plan usage 9% of week")
        #expect(StatusAccessibility.value(word: "Working", spend: "$0.42", hermesFound: true, fallback: true) == "Working, on API key, spend today $0.42")
        #expect(StatusAccessibility.value(word: "Idle", spend: nil, hermesFound: true, fallback: true) == "Idle, on API key")
        #expect(StatusAccessibility.value(word: "Working", spend: "$1.23", hermesFound: true) == "Working, spend today $1.23")
        #expect(StatusAccessibility.value(word: "Idle", spend: nil, hermesFound: false, plan: "9% of week") == "Hermes not found")
    }
}

@Suite struct PlanChartTests {
    private let week = pw("week", 62, resets: T0 + 4 * 86_400)

    @Test func domainPrefersWeekThenBinding() {
        let start = Date(timeIntervalSince1970: T0 + 4 * 86_400 - 604_800)
        #expect(PlanChart.domain(week) == start...Date(timeIntervalSince1970: T0 + 4 * 86_400))
        let withWeek = PlanView(windows: [PlanWindowView(window: pw("session", 90, period: 18_000)), PlanWindowView(window: week)], binding: pw("session", 90, period: 18_000))
        #expect(PlanChart.chartWindow(withWeek)?.id == "week")
        let s = pw("session", 90, period: 18_000)
        #expect(PlanChart.chartWindow(PlanView(windows: [PlanWindowView(window: s)], binding: s))?.id == "session")
        let noPeriod = pw("x", 5, period: nil)
        #expect(PlanChart.chartWindow(PlanView(windows: [PlanWindowView(window: noPeriod)], binding: noPeriod)) == nil)
        let noReset = pw("week", 5, resets: nil)
        #expect(PlanChart.domain(noReset) == nil)
        #expect(PlanChart.chartWindow(PlanView(windows: [PlanWindowView(window: week, reset: true)], binding: nil)) == nil)
    }

    @Test func seriesKeepsOnlyThisWindowAndAppendsLive() {
        let start = T0 + 4 * 86_400 - 604_800
        let history: [[Double]] = [[start - 3600, 95], [start + 3600, 2], [start + 86_400, 20], [T0 - 3600, 60], [T0 + 7200, 70], [1, 2, 3]]
        let s = PlanChart.series(history: history, live: week, now: now0)
        #expect(s.map(\.p) == [2, 20, 60, 62])                            // last week's 95% and future samples excluded
        #expect(s.last?.t == now0)
        #expect(PlanChart.series(history: [], live: week, now: now0).count == 1)
        #expect(PlanChart.series(history: history, live: pw("x", 5, period: nil), now: now0).isEmpty)
    }

    @Test func chartHiddenBelowTwoSamples() {
        #expect(!PlanChart.isDrawable(PlanChart.series(history: [], live: week, now: now0)))      // live point only: a lone dot
        #expect(!PlanChart.isDrawable([]))
        #expect(PlanChart.isDrawable(PlanChart.series(history: [[T0 - 3600, 60]], live: week, now: now0)))
    }

    @Test func liveReadingsOwnHourBucketIsNotASecondSample() {
        // One fetch 40 min ago: the ledger holds it under its hour; with the live point that must still be one sample.
        let fetched = now0.addingTimeInterval(-2400)
        let hour = (fetched.timeIntervalSince1970 / 3600).rounded(.down) * 3600
        let own = PlanChart.series(history: [[hour, 62]], live: week, now: now0, fetchedAt: fetched)
        #expect(own.count == 1 && !PlanChart.isDrawable(own))
        // An earlier hour is real history.
        let two = PlanChart.series(history: [[hour - 3600, 50], [hour, 62]], live: week, now: now0, fetchedAt: fetched)
        #expect(two.map(\.p) == [50, 62])
    }

    /// Review items 9 and 11: the live point sits at the reading's `fetched_at`, not at `now`, so a dimmed reading is not
    /// drawn as current and the series does not change from one poll to the next.
    @Test func livePointSitsAtFetchTime() {
        let fetched = now0.addingTimeInterval(-3 * 3600)
        let hist: [[Double]] = [[T0 - 86_400, 40]]
        let a = PlanChart.series(history: hist, live: week, now: now0, fetchedAt: fetched)
        #expect(a.last?.t == fetched && a.map(\.p) == [40, 62])
        #expect(PlanChart.series(history: hist, live: week, now: now0.addingTimeInterval(5), fetchedAt: fetched) == a)   // next poll: identical
        // A fetch time in the future (clock skew) is capped at now; a fetch before the window starts is clamped into it.
        #expect(PlanChart.series(history: [], live: week, now: now0, fetchedAt: now0.addingTimeInterval(60)).last?.t == now0)
        let start = PlanChart.domain(week)!.lowerBound
        #expect(PlanChart.series(history: [], live: week, now: now0, fetchedAt: start.addingTimeInterval(-3600)).last?.t == start)
    }

    @Test func paceClockIsFlooredToTheMinute() {
        let base = Date(timeIntervalSince1970: (T0 / 60).rounded(.down) * 60)
        #expect(PlanChart.paceClock(base) == base)
        #expect(PlanChart.paceClock(base.addingTimeInterval(1.5)) == base && PlanChart.paceClock(base.addingTimeInterval(59.9)) == base)
        #expect(PlanChart.paceClock(base.addingTimeInterval(60)) == base.addingTimeInterval(60))
    }

    @Test func chartCaptionAndLegend() {
        #expect(PlanText.chartCaption(pw("week", 9)) == "This week")
        #expect(PlanText.chartCaption(pw("session", 9)) == "This session")
        #expect(PlanText.chartCaption(pw("opus_week", 9)) == "Opus week")
        #expect(PlanText.paceLegend == "pace")
    }

    @Test func paceAtMidWeekIsFifty() {
        let dom = Date(timeIntervalSince1970: T0 - 302_400)...Date(timeIntervalSince1970: T0 + 302_400)
        #expect(PlanChart.pace(at: now0, domain: dom) == 50)
        #expect(PlanChart.pace(at: now0.addingTimeInterval(-1e6), domain: dom) == 0)
        #expect(PlanChart.pace(at: now0.addingTimeInterval(1e6), domain: dom) == 100)
    }
}

@Suite struct BillingLoaderTests {
    private func load(_ root: URL, at now: Date = now0, history: SpendHistoryStore? = nil) async -> Snapshot {
        await SnapshotLoader(paths: HermesPaths(root: root), calendar: cal, ps: { "" }, cwd: { _ in nil }, spendHistory: history).load(now: now)
    }

    @Test func noBillingFileIsTheOldUI() async {
        let s = await load(Fx.root)
        #expect(s.billing == nil && s.billingDisplay == .dollars && s.planHistory.isEmpty)
        #expect(s.spend.today > 0 && abs(s.spend.apiToday - s.spend.today) < 1e-9 && s.spend.planToday == 0)
        #expect(s.spend.apiDays.map(\.cost) == s.spend.days.map(\.cost))
    }

    @Test func planRoot() async {
        let s = await load(Fx.plan)
        guard case .plan(let p) = s.billingDisplay else { Issue.record("not plan"); return }
        #expect(p.binding?.id == "week" && p.binding?.usedPercent == 62)
        #expect(s.spend.planToday > 0 && s.spend.apiToday == 0)
        #expect(s.planHistory["session"]?.last?[1] == 41 && s.planHistory["week"]?.last?[1] == 62)
    }

    @Test func planRootBindingIsSessionWhenItIsHighest() async throws {
        let root = tempDir().appendingPathComponent("hermes")
        try FileManager.default.copyItem(at: Fx.plan, to: root)
        let url = root.appendingPathComponent("notes/pulse_billing.json")
        var text = try String(contentsOf: url, encoding: .utf8)
        text = text.replacingOccurrences(of: "\"used_percent\": 62.0", with: "\"used_percent\": 9.0")
        try text.write(to: url, atomically: true, encoding: .utf8)
        let s = await load(root)
        guard case .plan(let p) = s.billingDisplay else { Issue.record("not plan"); return }
        #expect(p.binding?.id == "session" && p.binding?.usedPercent == 41)
    }

    @Test func fallbackRoot() async {
        let s = await load(Fx.fallback)
        guard case .apiKey(let f?) = s.billingDisplay else { Issue.record("not fallback"); return }
        #expect(f.reason == "five_hour" && f.until == Date(timeIntervalSince1970: T0 + 9000))
        let pv = BillingDeriver.planView(s.billing!, now: now0)
        #expect(pv.windows.allSatisfy(\.dimmed) && pv.windows.first?.ageText == "40m ago" && pv.binding?.id == "session")
        #expect(s.spend.apiToday == s.spend.today)
    }

    @Test func ageTextAloneIsNotNewContent() async throws {
        let root = tempDir().appendingPathComponent("hermes")
        try FileManager.default.copyItem(at: Fx.plan, to: root)
        let url = root.appendingPathComponent("notes/pulse_billing.json")
        var obj = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var usage = try #require(obj["usage"] as? [String: Any]); usage["fetched_at"] = T0 - 1859.5; obj["usage"] = usage
        try JSONSerialization.data(withJSONObject: obj).write(to: url)
        let l = SnapshotLoader(paths: HermesPaths(root: root), calendar: cal, ps: { "" }, cwd: { _ in nil })
        let a = await l.load(now: now0)
        let b = await l.load(now: now0.addingTimeInterval(1))
        guard case .plan(let pa) = a.billingDisplay, case .plan(let pb) = b.billingDisplay else { Issue.record("not plan"); return }
        #expect(pa.windows[0].ageText == "30m ago" && pb.windows[0].ageText == "31m ago")
        #expect(a.sameContent(as: b))                                  // only the age text moved
        let c = await l.load(now: now0.addingTimeInterval(2000))      // file went stale: dollars again
        #expect(!a.sameContent(as: c) && c.billingDisplay == .dollars)
    }

    /// Review item 8: the writer stops while the user is on the subscription. The display goes back to dollars after
    /// 15 minutes, but new spend keeps going to the plan bucket for an hour, so it never shows up as API-key spend.
    @Test func staleFileAfterAFreshSubscriptionFileKeepsThePlanBucket() async throws {
        let root = tempDir().appendingPathComponent("hermes")
        try FileManager.default.copyItem(at: Fx.plan, to: root)
        let db = root.appendingPathComponent("state.db")
        func spendMore(_ usd: Double) {
            let h = openWriter(db)
            execSQL(h, "UPDATE sessions SET estimated_cost_usd = estimated_cost_usd + \(usd), actual_cost_usd = NULL WHERE id = 's-cli-live';")
            sqlite3_close(h)
        }
        let l = SnapshotLoader(paths: HermesPaths(root: root), calendar: cal, ps: { "" }, cwd: { _ in nil })
        let a = await l.load(now: now0)                                      // fresh subscription file
        #expect(a.billingDisplay.isPlan && a.spend.apiToday == 0)
        spendMore(1.0)
        let b = await l.load(now: now0.addingTimeInterval(1200))             // file is 21 min old: stale
        #expect(b.billingDisplay == .dollars)
        #expect(b.spend.apiToday == 0 && abs(b.spend.planToday - a.spend.planToday - 1.0) < 1e-9)
        spendMore(0.5)
        let c = await l.load(now: now0.addingTimeInterval(900 + 3600 + 60))  // past the one-hour hold: the 1.0.0 rule
        #expect(abs(c.spend.apiToday - 0.5) < 1e-9 && abs(c.spend.planToday - b.spend.planToday) < 1e-9)
    }

    @Test func planOnlyChangeIsPersisted() async throws {
        let root = tempDir().appendingPathComponent("hermes")
        try FileManager.default.copyItem(at: Fx.plan, to: root)
        let store = SpendHistoryStore(url: tempDir().appendingPathComponent("spend.json"))
        let l = SnapshotLoader(paths: HermesPaths(root: root), calendar: cal, ps: { "" }, cwd: { _ in nil }, spendHistory: store)
        _ = await l.load(now: now0)
        #expect(store.load().planLastFetch == T0 - 160)
        let url = root.appendingPathComponent("notes/pulse_billing.json")
        var obj = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        obj["updated_at"] = T0 + 290
        var usage = try #require(obj["usage"] as? [String: Any]); usage["fetched_at"] = T0 + 280; obj["usage"] = usage
        try JSONSerialization.data(withJSONObject: obj).write(to: url)
        let s = await l.load(now: now0.addingTimeInterval(300))      // same db: only the plan sample changed
        #expect(store.load().planLastFetch == T0 + 280)
        #expect(s.planHistory["week"]?.count ?? 0 >= 1)
    }
}

@Suite struct BillingFlagsTests {
    @Test func collapseAcceptsPlan() {
        var c = CollapseSet(["plan", "bogus"])
        #expect(c.isCollapsed("plan") && c.encoded == ["plan"])
        c.toggle("plan")
        #expect(!c.isCollapsed("plan"))
    }
    @Test func seedHistoryFlag() {
        #expect(PreviewFlags.parse(["x", "--seed-history", "fixtures/variants/plan_history.json"]).seedHistory == "fixtures/variants/plan_history.json")
        #expect(PreviewFlags.parse(["x", "--seed-history", "--toast"]).seedHistory == nil)
        #expect(PreviewFlags.parse(["x"]).seedHistory == nil)
    }
    @Test func seedHistoryFixtureDecodes() throws {
        let st = try JSONDecoder().decode(SpendLedgerState.self, from: Data(contentsOf: Fx.variant("plan_history.json")))
        #expect(st.version == 3 && (st.planHours["week"]?.count ?? 0) > 10)
        #expect(st.modeDays.allSatisfy { $0.value.count == 2 })
    }
}
