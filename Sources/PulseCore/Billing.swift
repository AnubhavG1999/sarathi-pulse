import Foundation

// MARK: notes/pulse_billing.json (optional, written on the Hermes side; Pulse only reads it)

/// One plan usage window ("Session", "Week", ...). `usedPercent` is already a percentage in 0...100.
public struct PlanWindow: Sendable, Equatable {
    public var id: String
    public var label: String
    public var usedPercent: Double
    public var resetsAt: Date?
    public var period: TimeInterval?
    public init(id: String, label: String, usedPercent: Double, resetsAt: Date? = nil, period: TimeInterval? = nil) {
        self.id = id; self.label = label; self.usedPercent = usedPercent; self.resetsAt = resetsAt; self.period = period
    }
}

/// Hermes has fallen back from the subscription to an API key. Present only while the file says `active: true`.
public struct FallbackInfo: Sendable, Equatable {
    public var since: Date?
    public var until: Date?
    /// One of `BillingFile.knownReasons`.
    public var reason: String
    public init(since: Date? = nil, until: Date? = nil, reason: String = "other") { self.since = since; self.until = until; self.reason = reason }
}

public struct BillingFile: Sendable, Equatable {
    public enum Mode: String, Sendable { case subscription, apiKey = "api_key", unknown }
    public var mode: Mode
    public var label: String?
    public var provider: String?
    public var updatedAt: Date
    /// Only set when the file says `active: true`.
    public var fallback: FallbackInfo?
    public var usageFetchedAt: Date?
    public var windows: [PlanWindow]

    public static let maxBytes = 64 * 1024
    public static let maxWindows = 6
    public static let knownReasons: Set<String> = ["five_hour", "seven_day", "seven_day_opus", "seven_day_sonnet", "rate_limit", "auth", "other"]

    public init(mode: Mode, label: String? = nil, provider: String? = nil, updatedAt: Date, fallback: FallbackInfo? = nil,
                usageFetchedAt: Date? = nil, windows: [PlanWindow] = []) {
        self.mode = mode; self.label = label; self.provider = provider; self.updatedAt = updatedAt; self.fallback = fallback
        self.usageFetchedAt = usageFetchedAt; self.windows = windows
    }

    /// Default display label per known window id; unknown ids show the id itself.
    public static func defaultLabel(_ id: String) -> String {
        switch id {
        case "session": "Session"
        case "week": "Week"
        case "opus_week": "Opus week"
        case "sonnet_week": "Sonnet week"
        default: id
        }
    }

    /// Default period per known window id; an unknown id without a period gets no chart.
    public static func defaultPeriod(_ id: String) -> TimeInterval? {
        switch id {
        case "session": 18_000
        case "week", "opus_week", "sonnet_week": 604_800
        default: nil
        }
    }

    /// Accepts only plain labels (letters, digits, space, dot, underscore, hyphen; 1-32 chars) and never anything with "@".
    public static func safeLabel(_ raw: String?) -> String? {
        guard let t = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty, !t.contains("@") else { return nil }
        return t.range(of: #"^[\p{L}\p{N} ._-]{1,32}$"#, options: .regularExpression) != nil ? t : nil
    }
}

/// nil for a missing, oversize (> 64 KB), garbled or wrong-version file, or one without `updated_at`.
/// Every field is sanitised here; nothing from the file reaches the UI unchecked.
public func readBilling(_ url: URL) -> BillingFile? {
    guard let st = FileStamp.of(url), st.size <= BillingFile.maxBytes else { return nil }
    guard case .ok(let obj) = loadJSONFile(url), let d = obj as? JSONDict else { return nil }
    guard d.num(for: ["version"]) == 1, let updated = d.date(for: ["updated_at"]), let rawMode = d.str(for: ["mode"]) else { return nil }
    let mode = BillingFile.Mode(rawValue: rawMode.trimmingCharacters(in: .whitespaces).lowercased()) ?? .unknown
    let provider = d.str(for: ["provider"]).map { Sanitizer.safeLine($0, max: 24) }.flatMap { $0.isEmpty ? nil : $0 }
    var fallback: FallbackInfo?
    if let f = d["fallback"] as? JSONDict, f.bool(for: ["active"]) == true {
        let r = (f.str(for: ["reason"]) ?? "").lowercased()
        fallback = FallbackInfo(since: f.date(for: ["since"]), until: f.date(for: ["until"]),
                                reason: BillingFile.knownReasons.contains(r) ? r : "other")
    }
    var fetchedAt: Date?
    var windows: [PlanWindow] = []
    if let u = d["usage"] as? JSONDict, let fetched = u.date(for: ["fetched_at"]) {
        fetchedAt = fetched
        for case let w as JSONDict in ((u["windows"] as? [Any]) ?? []).prefix(BillingFile.maxWindows) {
            guard let id = w.str(for: ["id"]), id.range(of: #"^[a-z0-9_]{1,24}$"#, options: .regularExpression) != nil,
                  let p = w.num(for: ["used_percent"]), p.isFinite else { continue }
            let label = w.str(for: ["label"]).map { Sanitizer.safeLine($0, max: 24) }.flatMap { $0.isEmpty ? nil : $0 }
            let period = w.num(for: ["period_seconds"]).flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? BillingFile.defaultPeriod(id)
            windows.append(PlanWindow(id: id, label: label ?? BillingFile.defaultLabel(id), usedPercent: min(100, max(0, p)),
                                      resetsAt: w.date(for: ["resets_at"]), period: period))
        }
    }
    return BillingFile(mode: mode, label: BillingFile.safeLabel(d.str(for: ["label"])), provider: provider, updatedAt: updated,
                       fallback: fallback, usageFetchedAt: fetchedAt, windows: windows)
}

// MARK: Display derivation (pure)

public enum WindowFreshness: Sendable, Equatable { case live, dated(ageText: String), hidden }

public struct PlanWindowView: Sendable, Equatable {
    public var window: PlanWindow
    /// `resetsAt` has passed: shown as "reset · waiting for update", no bar, never the binding window.
    public var reset: Bool
    /// Usage older than 30 minutes: drawn at reduced opacity with "as of ...".
    public var dimmed: Bool
    /// "40m ago" when dimmed.
    public var ageText: String?
    public init(window: PlanWindow, reset: Bool = false, dimmed: Bool = false, ageText: String? = nil) {
        self.window = window; self.reset = reset; self.dimmed = dimmed; self.ageText = ageText
    }
}

public struct PlanView: Sendable, Equatable {
    public var windows: [PlanWindowView]
    /// The most-used valid window (shown in the menu bar); nil when there is none.
    public var binding: PlanWindow?
    public var label: String?
    public var provider: String?
    public init(windows: [PlanWindowView] = [], binding: PlanWindow? = nil, label: String? = nil, provider: String? = nil) {
        self.windows = windows; self.binding = binding; self.label = label; self.provider = provider
    }
}

public enum BillingDisplay: Sendable, Equatable {
    /// No file, a stale file, or `mode: unknown`: exactly the 1.0.0 UI.
    case dollars
    /// On the subscription.
    case plan(PlanView)
    /// On an API key; `fallback` is set when the subscription hit a limit.
    case apiKey(fallback: FallbackInfo?)

    public var isPlan: Bool { if case .plan = self { true } else { false } }
    public var isAPIKey: Bool { if case .apiKey = self { true } else { false } }
    public var fallback: FallbackInfo? { if case .apiKey(let f) = self { f } else { nil } }
}

public enum BillingDeriver {
    /// The file counts for 15 minutes (three missed 5-minute ticks), and up to 2 minutes into the future (clock skew).
    public static let freshFor: TimeInterval = 900, futureSkew: TimeInterval = 120
    /// Usage up to 30 minutes old is live; up to 6 hours it is shown dimmed; older usage is hidden.
    public static let windowLive: TimeInterval = 1800, windowHide: TimeInterval = 21_600
    /// Fixed plan warning level (owner decision: no Settings control). A binding window at or above it turns the dot amber.
    public static let planWarn: Double = 80

    public static func isFresh(_ f: BillingFile, now: Date) -> Bool {
        let age = now.timeIntervalSince(f.updatedAt)
        return age >= -futureSkew && age <= freshFor
    }

    /// A fresh file that names a mode. `mode: unknown` (another provider, another pool strategy) never offers plan usage,
    /// so it does not switch the menu bar toggle's title to "spend or plan usage".
    public static func countsAsSeen(_ f: BillingFile, now: Date) -> Bool { f.mode != .unknown && isFresh(f, now: now) }

    public static func display(_ f: BillingFile?, now: Date) -> BillingDisplay {
        guard let f, isFresh(f, now: now) else { return .dollars }
        switch f.mode {
        case .unknown: return .dollars
        case .apiKey: return .apiKey(fallback: f.fallback)
        case .subscription: return .plan(planView(f, now: now))
        }
    }

    public static func freshness(fetchedAt: Date?, now: Date) -> WindowFreshness {
        guard let fetchedAt else { return .hidden }
        let age = now.timeIntervalSince(fetchedAt)
        if age <= windowLive { return .live }
        if age <= windowHide { return .dated(ageText: Fmt.past(fetchedAt, now: now)) }
        return .hidden
    }

    /// The plan view of any file (also used, dimmed, under the API-key fallback).
    public static func planView(_ f: BillingFile, now: Date) -> PlanView {
        var views: [PlanWindowView] = []
        switch freshness(fetchedAt: f.usageFetchedAt, now: now) {
        case .hidden: break
        case .live: views = f.windows.map { PlanWindowView(window: $0, reset: isReset($0, now: now)) }
        case .dated(let age): views = f.windows.map { PlanWindowView(window: $0, reset: isReset($0, now: now), dimmed: true, ageText: age) }
        }
        return PlanView(windows: views, binding: binding(views), label: f.label, provider: f.provider)
    }

    static func isReset(_ w: PlanWindow, now: Date) -> Bool { w.resetsAt.map { $0 <= now } ?? false }

    /// Highest percentage; ties go to the shorter period (session wins), then to file order. Reset windows never count.
    public static func binding(_ ws: [PlanWindowView]) -> PlanWindow? {
        var best: PlanWindow?
        for v in ws where !v.reset && v.window.usedPercent.isFinite {
            let w = v.window
            guard let b = best else { best = w; continue }
            if w.usedPercent > b.usedPercent || (w.usedPercent == b.usedPercent && (w.period ?? .infinity) < (b.period ?? .infinity)) { best = w }
        }
        return best
    }

    public static func shortName(_ w: PlanWindow) -> String {
        switch w.id {
        case "session": "session"
        case "week": "week"
        case "opus_week": "Opus wk"
        case "sonnet_week": "Sonnet wk"
        default: String(Sanitizer.safeLine(w.label, max: 24).prefix(10))
        }
    }

    /// Spend observed while on the subscription goes to the plan bucket of the ledger; everything else to the API bucket.
    public static func ledgerMode(_ d: BillingDisplay) -> LedgerMode { d.isPlan ? .plan : .api }

    /// How long after a subscription file goes stale its mode still decides the ledger bucket.
    public static let attributionHold: TimeInterval = 3600

    /// Ledger bucket for newly observed spend. Usually the displayed mode (`ledgerMode(display(f))`). One exception: a file
    /// that said `subscription` and went stale less than `attributionHold` ago (the writer stopped or missed ticks) keeps
    /// the plan bucket, even though the display has already gone back to dollars. Otherwise notional plan cost would land
    /// in the API bucket and later show up as real API-key spend. After the hold, or without any file, it is the API
    /// bucket (exactly 1.0.0). The stale file on disk is itself the last fresh mode, so this needs no extra state.
    public static func attributionMode(_ f: BillingFile?, now: Date) -> LedgerMode {
        guard let f else { return .api }
        if isFresh(f, now: now) { return ledgerMode(display(f, now: now)) }
        let age = now.timeIntervalSince(f.updatedAt)
        return f.mode == .subscription && age > freshFor && age <= freshFor + attributionHold ? .plan : .api
    }

    /// The dollar figure that counts against the budget: API-key spend in `.apiKey`, the 1.0.0 total in `.dollars`, none in `.plan`.
    public static func budgetFigure(_ d: BillingDisplay, spend: Spend) -> Double {
        switch d {
        case .dollars: spend.today
        case .apiKey: spend.apiToday
        case .plan: 0
        }
    }
}

// MARK: Text

public enum PlanText {
    public static let sectionTitle = "Plan usage"
    public static let notReported = "Usage not reported yet"
    public static let resetWaiting = "reset · waiting for update"
    public static func asOf(_ age: String) -> String { "as of \(age)" }
    public static let chartTooltip = "Used % so far (line) against an even pace (dotted). Dot = now; its label turns amber above pace or at 80%."
    public static let paceLegend = "pace"
    /// Collapsed plan section summary under the API-key fallback (explains the amber dot without expanding).
    public static let fallbackSummary = "On API key"

    /// Caption over the chart: "This week", "This session", otherwise the window's own label ("Opus week").
    public static func chartCaption(_ w: PlanWindow) -> String {
        switch w.id {
        case "week": "This week"
        case "session": "This session"
        default: Sanitizer.safeLine(w.label, max: 24)
        }
    }
    public static let apiValueTooltip = "What today's subscription turns would cost at API list prices (from Hermes's estimates). Not money spent."

    public static func menuBar(_ w: PlanWindow) -> String { "\(Int(w.usedPercent.rounded()))%" }
    public static func headerSuffix(_ w: PlanWindow) -> String { " " + BillingDeriver.shortName(w) }
    /// "9% of week" (VoiceOver value of the status item).
    public static func accessibility(_ w: PlanWindow) -> String { "\(menuBar(w)) of \(BillingDeriver.shortName(w))" }
    /// One VoiceOver label for the panel header's "9% week" (otherwise read as two separate pieces).
    public static func headerAccessibility(_ w: PlanWindow) -> String { "Plan usage \(accessibility(w))" }

    /// "1 PM" / "1:30 PM" (locale-aware hour, minutes only when not on the hour).
    static func clock(_ d: Date, calendar: Calendar, locale: Locale) -> String {
        let base = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).hour(.defaultDigits(amPM: .abbreviated))
        return d.formatted(calendar.component(.minute, from: d) == 0 ? base : base.minute(.twoDigits))
    }

    /// "4 PM" today, "tomorrow 4 PM", otherwise "Wed 4 PM".
    static func when(_ d: Date, now: Date, calendar: Calendar, locale: Locale) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: d)).day ?? 0
        let t = clock(d, calendar: calendar, locale: locale)
        if days == 0 { return t }
        if days == 1 { return "tomorrow \(t)" }
        let wd = d.formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).weekday(.abbreviated))
        return "\(wd) \(t)"
    }

    /// "resets in 3h 20m" within 12 hours, otherwise "resets Wed 1 PM" (or "resets tomorrow 1 PM").
    public static func resets(_ d: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let s = d.timeIntervalSince(now)
        if s <= 12 * 3600 { return "resets " + Fmt.future(d, now: now, calendar: calendar, locale: locale) }
        return "resets " + when(d, now: now, calendar: calendar, locale: locale)
    }

    /// "On API key · plan limit until Wed 1 PM", or "On API key · plan limit reached" without a future `until`.
    public static func fallbackLine(_ f: FallbackInfo, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard let u = f.until, u > now else { return "On API key · plan limit reached" }
        return "On API key · plan limit until " + when(u, now: now, calendar: calendar, locale: locale)
    }

    /// "Claude plan: Week 9% (resets Wed 1 PM), Session 41% (resets in 2h). Percent of the most-used window."
    public static func menuBarTooltip(_ p: PlanView, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let name = p.provider?.lowercased() == "anthropic" ? "Claude plan" : "Plan"
        let parts = p.windows.map { v -> String in
            if v.reset { return "\(v.window.label) reset" }
            var s = "\(v.window.label) \(menuBar(v.window))"
            if let r = v.window.resetsAt { s += " (\(resets(r, now: now, calendar: calendar, locale: locale)))" }
            return s
        }
        guard !parts.isEmpty else { return "\(name): usage not reported yet." }
        var t = "\(name): " + parts.joined(separator: ", ") + ". Percent of the most-used window."
        if let age = p.windows.first(where: \.dimmed)?.ageText { t += " As of \(age)." }
        return t
    }

    /// Header tip: "Most-used plan window: Week, resets Wed 1 PM".
    public static func headerTooltip(_ w: PlanWindow, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        var t = "Most-used plan window: \(w.label)"
        if let r = w.resetsAt { t += ", " + resets(r, now: now, calendar: calendar, locale: locale) }
        return t
    }

    public static func apiValueLine(_ v: Double) -> String { "API value today \(Fmt.money(v))" }

    public static func toggleTitle(billingPresent: Bool) -> String {
        billingPresent ? "Show spend or plan usage in menu bar" : "Show spend in menu bar"
    }

    /// "Week: 9% used, 28% of the week elapsed".
    public static func chartTip(_ w: PlanWindow, pace: Double) -> String {
        let unit = w.id == "session" ? "session" : "week"
        return "\(w.label): \(menuBar(w)) used, \(Int(pace.rounded()))% of the \(unit) elapsed"
    }

    /// VoiceOver label of the chart: "Week: 42% used, 30% of the week elapsed, above pace, resets Wed 1 PM".
    public static func chartAccessibility(_ w: PlanWindow, pace: Double, status: PaceStatus, now: Date,
                                          calendar: Calendar = .current, locale: Locale = .current) -> String {
        var t = chartTip(w, pace: pace) + ", " + status.phrase
        if let r = w.resetsAt, r > now { t += ", " + resets(r, now: now, calendar: calendar, locale: locale) }
        return t
    }
}

// MARK: Chart (pure geometry inputs)

public struct PlanPoint: Sendable, Equatable {
    public var t: Date
    public var p: Double
    public init(t: Date, p: Double) { self.t = t; self.p = p }
}

public enum PlanChart {
    /// The week window when it has a period and a reset time and has not reset; otherwise the binding window under the same rule.
    public static func chartWindow(_ p: PlanView) -> PlanWindow? {
        func usable(_ w: PlanWindow) -> Bool { domain(w) != nil }
        if let wk = p.windows.first(where: { $0.window.id == "week" && !$0.reset }), usable(wk.window) { return wk.window }
        if let b = p.binding, usable(b) { return b }
        return nil
    }

    /// [resetsAt - period, resetsAt]; nil without both.
    public static func domain(_ w: PlanWindow) -> ClosedRange<Date>? {
        guard let r = w.resetsAt, let per = w.period, per.isFinite, per > 0 else { return nil }
        return r.addingTimeInterval(-per)...r
    }

    /// History samples (`[[epoch, percent]]`) inside the domain and before the live point, oldest first, plus the live point.
    /// y stays on a fixed 0...100 scale (not max-normalised), so the pace diagonal means something.
    /// `fetchedAt` is the live reading's `usage.fetched_at`. The live point sits there (clamped to the domain), not at `now`:
    /// a dimmed reading hours old is not drawn as if it were current, and the dot does not move on every poll. Only without
    /// a fetch time does it fall back to `now`. The ledger files that same reading under its hour (`SpendLedger.recordPlan`),
    /// so that hour's bucket and anything after it are dropped; otherwise one fetch would count as two samples.
    public static func series(history: [[Double]], live: PlanWindow, now: Date, fetchedAt: Date? = nil) -> [PlanPoint] {
        guard let dom = domain(live) else { return [] }
        let nowT = min(max(min(fetchedAt ?? now, now), dom.lowerBound), dom.upperBound)
        let liveHour = fetchedAt.map { Date(timeIntervalSince1970: ($0.timeIntervalSince1970 / 3600).rounded(.down) * 3600) }
        var pts = history.compactMap { pair -> PlanPoint? in
            guard pair.count == 2, pair[0].isFinite, pair[1].isFinite else { return nil }
            let t = Date(timeIntervalSince1970: pair[0])
            guard dom.contains(t), t < nowT, liveHour.map({ t < $0 }) ?? true else { return nil }
            return PlanPoint(t: t, p: min(100, max(0, pair[1])))
        }.sorted { $0.t < $1.t }
        if let last = pts.last, last.t == nowT { pts.removeLast() }
        pts.append(PlanPoint(t: nowT, p: min(100, max(0, live.usedPercent))))
        return pts
    }

    /// A chart needs a line: at least 2 samples (history plus the live point). One sample would draw a lone dot.
    public static func isDrawable(_ pts: [PlanPoint]) -> Bool { pts.count >= 2 }

    /// `now` floored to the whole minute: the pace input then changes once a minute rather than on every poll.
    public static func paceClock(_ now: Date) -> Date {
        Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 60).rounded(.down) * 60)
    }

    /// Elapsed fraction of the domain as a percentage (0...100).
    public static func pace(at now: Date, domain: ClosedRange<Date>) -> Double {
        let span = domain.upperBound.timeIntervalSince(domain.lowerBound)
        guard span > 0 else { return 0 }
        return min(100, max(0, now.timeIntervalSince(domain.lowerBound) / span * 100))
    }
}

// MARK: Menu bar text

/// What sits next to the menu bar dot, its colour and its tooltip.
public struct MenuBarText: Sendable, Equatable {
    public var text: String?
    public var amber: Bool
    public var tooltip: String

    public static func make(display: BillingDisplay, spend: Spend, budget: Double, showBudget: Bool, show: Bool,
                            planWarn: Double = BillingDeriver.planWarn, now: Date = Date(),
                            calendar: Calendar = .current, locale: Locale = .current) -> MenuBarText {
        guard show else { return MenuBarText(text: nil, amber: false, tooltip: "") }
        switch display {
        case .dollars:
            let p = SpendPresentation.make(today: spend.today, budget: budget, showBudget: showBudget)
            return MenuBarText(text: p.amount, amber: p.overBudget,
                               tooltip: SpendPresentation.menuBarTooltip(partialSince: spend.partialSince, calendar: calendar, locale: locale))
        case .apiKey(let f):
            let p = SpendPresentation.make(today: spend.apiToday, budget: budget, showBudget: showBudget)
            var tip = SpendPresentation.menuBarTooltip(partialSince: spend.partialSince, calendar: calendar, locale: locale)
            if let f { tip = PlanText.fallbackLine(f, now: now, calendar: calendar, locale: locale) + ". " + tip }
            // Fallback means real API credit is being spent: the text goes amber with the dot.
            return MenuBarText(text: p.amount, amber: p.overBudget || f != nil, tooltip: tip)
        case .plan(let pv):
            return MenuBarText(text: pv.binding.map(PlanText.menuBar), amber: (pv.binding?.usedPercent ?? 0) >= planWarn,
                               tooltip: PlanText.menuBarTooltip(pv, now: now, calendar: calendar, locale: locale))
        }
    }
}
