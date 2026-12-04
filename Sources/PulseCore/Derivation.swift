import Foundation

public enum CostAggregator {
    public static func aggregate(_ rows: [SpendRow], now: Date, calendar: Calendar) -> Spend {
        let today = calendar.startOfDay(for: now)
        let days: [Date] = (0..<7).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
        var byDay: [Date: Double] = [:]
        var tokens = TokenTotals()
        for r in rows {
            let d = calendar.startOfDay(for: r.startedAt)
            let c = (r.cost.isFinite && r.cost > 0) ? r.cost : 0
            byDay[d, default: 0] += c
            if d == today {
                tokens.input += max(0, r.tokens.input); tokens.output += max(0, r.tokens.output)
                tokens.cacheRead += max(0, r.tokens.cacheRead); tokens.cacheWrite += max(0, r.tokens.cacheWrite)
            }
        }
        return Spend(days: days.map { DayCost(day: $0, cost: byDay[$0] ?? 0) }, today: byDay[today] ?? 0, todayTokens: tokens)
    }
}

public struct DeriverInputs: Sendable {
    public var hermesFound: Bool
    public var db: Source<DBData>
    public var cron: Source<CronSummary>
    public var processes: Source<[BGProcess]>
    public var pulse: PulseNote?
    public var auto: AutoPulse?
    public var builds: [ClaudeBuild]
    public var gateway: GatewayStatus
    public var dbErrorStreak: Int
    public init(hermesFound: Bool, db: Source<DBData>, cron: Source<CronSummary>, processes: Source<[BGProcess]>, pulse: PulseNote?,
                builds: [ClaudeBuild], gateway: GatewayStatus, dbErrorStreak: Int = 0, auto: AutoPulse? = nil) {
        self.hermesFound = hermesFound; self.db = db; self.cron = cron; self.processes = processes; self.pulse = pulse
        self.builds = builds; self.gateway = gateway; self.dbErrorStreak = dbErrorStreak; self.auto = auto
    }
}

public enum StateDeriver {
    public static func derive(_ i: DeriverInputs, now: Date) -> Derived {
        let idleCard = RightNow(title: "Nothing running. Quiet.", detail: nil, since: nil, progress: nil, stepText: nil, eta: nil, dimmed: false, kind: .idle)
        guard i.hermesFound else {
            return Derived(state: .idle, rightNow: idleCard, subtitle: "Hermes not found at ~/.hermes")
        }
        let live = (i.db.value?.live ?? []).filter { now.timeIntervalSince($0.lastActivity) <= 90 }
        let subs = live.filter(\.isSubagent)
        let chats = live.filter { !$0.isSubagent }.sorted { $0.lastActivity > $1.lastActivity }
        let cron = i.cron.value
        let bg = (i.processes.value ?? []).filter(\.isRunning)
        let freshPulse = i.pulse.flatMap { $0.fresh ? $0 : nil }
        let freshAuto = i.auto.flatMap { $0.isActive ? $0 : nil }
        let stalePulse = i.pulse.flatMap { $0.fresh ? nil : $0 }
        let toolSession = chats.first { if case .tool = $0.activity { true } else { false } }

        // state (first match wins)
        var state = PulseState.idle
        if i.gateway == .down || !(cron?.recentFailures.isEmpty ?? true) || (i.db.isError && i.dbErrorStreak >= 3) { state = .problem }
        else if !i.builds.isEmpty { state = .building }
        else if freshPulse != nil || freshAuto?.kind == .tool || !subs.isEmpty || toolSession != nil || !(cron?.runningNow.isEmpty ?? true) || !bg.isEmpty { state = .working }
        else if !chats.isEmpty || freshAuto != nil { state = .thinking }

        // right now
        var rn = idleCard
        if let p = freshPulse {
            rn = pulseCard(p, dimmed: false)
            if let a = freshAuto { rn.secondary = a.label; rn.extraSessions = a.extraSessions }
        } else if let a = freshAuto {
            rn = RightNow(title: a.kind == .thinking && a.label == "Thinking" ? "Thinking…" : a.label, detail: nil, since: a.since, progress: nil,
                          stepText: nil, eta: nil, dimmed: false, kind: .auto, extraSessions: a.extraSessions, updatedAt: a.updatedAt, activity: a.tool)
        } else if let s = chats.first {
            var title = "Thinking…"
            if case .tool(let t) = s.activity { title = "Using \(t)" }
            rn = RightNow(title: title, detail: "\(Sanitizer.sourceDisplayName(s.source)) session", since: s.startedAt, progress: nil, stepText: nil, eta: nil, dimmed: false, kind: .session, liveIDs: [s.id], updatedAt: s.lastActivity)
        } else if let b = i.builds.max(by: { $0.elapsed < $1.elapsed }) {
            rn = RightNow(title: "Building \(b.label)", detail: "Claude Code", since: now.addingTimeInterval(-b.elapsed), progress: nil, stepText: nil, eta: nil, dimmed: false, kind: .build)
        } else if let j = cron?.runningNow.first {
            rn = RightNow(title: "Running \(j.name)", detail: "Scheduled job", since: j.lastRun, progress: nil, stepText: nil, eta: nil, dimmed: false, kind: .cron)
        } else if !subs.isEmpty {
            rn = RightNow(title: "\(subs.count) helper\(subs.count == 1 ? "" : "s") working", detail: nil, since: subs.map(\.startedAt).min(), progress: nil, stepText: nil, eta: nil, dimmed: false, kind: .helpers, liveIDs: subs.map(\.id))
        } else if let p = stalePulse {
            rn = pulseCard(p, dimmed: true)
        } else {
            let last = i.db.value?.lastActivity
            rn.detail = last.map { "Last active \(Fmt.past($0, now: now))" }
        }
        return Derived(state: state, rightNow: rn, subtitle: nil)
    }

    private static func pulseCard(_ p: PulseNote, dimmed: Bool) -> RightNow {
        var detail = p.detail
        if dimmed { detail = "Last update " + (detail ?? p.now) }
        return RightNow(title: p.now, detail: detail, since: p.startedAt, progress: p.step.map { Double($0.n) / Double($0.total) },
                        stepText: p.step.map { "Step \($0.n) of \($0.total)" }, eta: p.eta, dimmed: dimmed, kind: dimmed ? .stalePulse : .pulse,
                        stepRaw: p.step.map { "\($0.n)/\($0.total)" }, updatedAt: p.updatedAt)
    }
}

/// Downgrades apply only after 2 consecutive polls AND >= 6 s; upgrades and Problem apply immediately.
public struct Hysteresis: Sendable {
    public private(set) var shown: PulseState = .idle
    private var pending: (state: PulseState, count: Int, since: Date)?
    public init() {}
    public mutating func apply(_ s: PulseState, now: Date) -> PulseState {
        if s >= shown || s == .problem { shown = s; pending = nil; return shown }
        if let p = pending, p.state == s { pending = (s, p.count + 1, p.since) } else { pending = (s, 1, now) }
        if let p = pending, p.count >= 2, now.timeIntervalSince(p.since) >= 6 { shown = s; pending = nil }
        return shown
    }
}

/// Tracks when each session was first seen live. Pure value type; the model owns one instance.
public struct LiveTracker: Sendable, Equatable {
    public static let window: TimeInterval = 90
    struct Entry: Sendable, Equatable { var since: Date?; var notLiveSince: Date? }
    private var entries: [String: Entry] = [:]
    private var observedOnce = false
    public init() {}

    /// `live` = ids of sessions whose last_activity is within 90 s. Sessions live at the very first
    /// observation get an unknown start; later ones start at `now`. A session is forgotten once
    /// not-live for 90 s.
    public mutating func observe(live: Set<String>, now: Date) {
        for id in live {
            if entries[id] == nil { entries[id] = Entry(since: observedOnce ? now : nil, notLiveSince: nil) }
            else { entries[id]?.notLiveSince = nil }
        }
        for (id, e) in entries where !live.contains(id) {
            if let n = e.notLiveSince {
                if now.timeIntervalSince(n) >= Self.window { entries[id] = nil }
            } else { entries[id]?.notLiveSince = now }
        }
        observedOnce = true
    }

    /// Start of the live period, or nil when unknown / not tracked.
    public func liveSince(_ id: String) -> Date? { entries[id]?.since }

    /// Earliest known start for the ids; nil if none is tracked or any start is unknown.
    public func liveSince(_ ids: [String]) -> Date? {
        let starts = ids.map { liveSince($0) }
        guard !starts.isEmpty, !starts.contains(where: { $0 == nil }) else { return nil }
        return starts.compactMap { $0 }.min()
    }

    /// Elapsed text for the card: nil when the start is unknown; seconds under a minute.
    public static func elapsedText(since: Date?, now: Date) -> String? {
        since.map { Fmt.elapsed(now.timeIntervalSince($0)) }
    }
}
