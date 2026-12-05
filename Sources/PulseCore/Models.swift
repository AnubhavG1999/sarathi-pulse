import Foundation

public enum PulseState: Int, Sendable, Comparable {
    case idle, thinking, working, building, problem
    public static func < (a: PulseState, b: PulseState) -> Bool { a.rawValue < b.rawValue }
    public var word: String {
        switch self {
        case .idle: "Idle"
        case .thinking: "Thinking"
        case .working: "Working"
        case .building: "Building"
        case .problem: "Problem"
        }
    }
    public var isActive: Bool { self == .thinking || self == .working || self == .building }
}

public enum Source<T: Sendable>: Sendable {
    case ok(T), noData, error(String)
    public var value: T? { if case .ok(let v) = self { v } else { nil } }
    public var isError: Bool { if case .error = self { true } else { false } }
}

public enum ActivityLabel: Sendable, Equatable {
    case thinking
    case tool(String)
}

public struct LiveSession: Sendable, Identifiable, Equatable {
    public var id: String
    public var source: String
    public var startedAt: Date
    public var lastActivity: Date
    public var activity: ActivityLabel
    public var isSubagent: Bool
    public var model: String?
    public init(id: String, source: String, startedAt: Date, lastActivity: Date, activity: ActivityLabel, isSubagent: Bool, model: String?) {
        self.id = id; self.source = source; self.startedAt = startedAt; self.lastActivity = lastActivity
        self.activity = activity; self.isSubagent = isSubagent; self.model = model
    }
}

public struct ClaudeBuild: Sendable, Identifiable, Equatable {
    public var id: Int32
    public var elapsed: TimeInterval
    public var label: String
    public init(id: Int32, elapsed: TimeInterval, label: String) { self.id = id; self.elapsed = elapsed; self.label = label }
}

public struct TokenTotals: Sendable, Equatable {
    public var input = 0.0, output = 0.0, cacheRead = 0.0, cacheWrite = 0.0
    public init(input: Double = 0, output: Double = 0, cacheRead: Double = 0, cacheWrite: Double = 0) {
        self.input = input; self.output = output; self.cacheRead = cacheRead; self.cacheWrite = cacheWrite
    }
    public var cache: Double { cacheRead + cacheWrite }
}

public struct SpendRow: Sendable, Equatable {
    public var startedAt: Date
    public var cost: Double
    public var tokens: TokenTotals
    public init(startedAt: Date, cost: Double, tokens: TokenTotals) { self.startedAt = startedAt; self.cost = cost; self.tokens = tokens }
}

public struct DayCost: Sendable, Equatable { public var day: Date; public var cost: Double }
public struct Spend: Sendable, Equatable {
    public var days: [DayCost]
    public var today: Double
    public var todayTokens: TokenTotals
    /// Set when today's number only counts spend observed since this moment (app launched mid-day).
    public var partialSince: Date? = nil
    /// Today's spend split by billing mode (ledger v3). `apiToday + planToday == today` once the split covers the whole day.
    public var apiToday: Double = 0
    public var planToday: Double = 0
    /// Seven days of API-key spend, oldest first (same days as `days`).
    public var apiDays: [DayCost] = []
    public static let empty = Spend(days: [], today: 0, todayTokens: TokenTotals())
}

public struct DBData: Sendable, Equatable {
    public var live: [LiveSession]
    public var spendRows: [SpendRow]
    /// Every session's cumulative cost (input of `SpendLedger`).
    public var sessionCosts: [SessionCost] = []
    public var latestModel: String?
    public var lastActivity: Date?
    public var degraded: Bool
    /// Bumped by the store whenever it ran a fresh query; equality compares this instead of the (large) row arrays.
    public var generation: Int = 0
    public static func == (a: DBData, b: DBData) -> Bool {
        a.generation == b.generation && a.live == b.live && a.latestModel == b.latestModel
            && a.lastActivity == b.lastActivity && a.degraded == b.degraded
    }
}

extension Source: Equatable where T: Equatable {}

public struct CronJob: Sendable, Equatable, Identifiable {
    public var id: String { name + "|" + schedule }
    public var name: String
    public var schedule: String
    public var enabled: Bool
    public var state: String?
    public var nextRun: Date?
    public var lastRun: Date?
    public var lastStatus: String?
    public var isEvery: Bool { schedule.lowercased().hasPrefix("every") }
}

public struct CronSummary: Sendable, Equatable {
    public var comingUp: [CronJob]
    public var runningNow: [CronJob]
    public var failed: [CronJob]
    public var recentFailures: [CronJob]
    public var everyCount: Int
    public var everyFailed: Int
    public var healthLine: String { "\(everyCount) background watchers · \(everyFailed == 0 ? "all OK" : "\(everyFailed) failing")" }
}

public struct BGProcess: Sendable, Equatable, Identifiable {
    public var id: String { name + "\(elapsed ?? -1)" }
    public var name: String
    public var elapsed: TimeInterval?
    public var status: String?
    public var isRunning: Bool { status?.lowercased() == "running" }

    /// Most background processes the Helpers list shows.
    public static let displayCap = 5
    /// At most `displayCap` entries: running ones take a place first, and the original order is kept.
    public static func displayed(_ all: [BGProcess]) -> [BGProcess] {
        guard all.count > displayCap else { return all }
        let order = all.indices.filter { all[$0].isRunning } + all.indices.filter { !all[$0].isRunning }
        return order.prefix(displayCap).sorted().map { all[$0] }
    }
}

public struct PulseNote: Sendable, Equatable {
    public var now: String
    public var detail: String?
    public var startedAt: Date?
    public var step: (n: Int, total: Int)?
    public var eta: String?
    public var updatedAt: Date
    public var fresh: Bool
    public static func == (a: PulseNote, b: PulseNote) -> Bool {
        a.now == b.now && a.detail == b.detail && a.startedAt == b.startedAt && a.step?.n == b.step?.n
            && a.step?.total == b.step?.total && a.eta == b.eta && a.updatedAt == b.updatedAt && a.fresh == b.fresh
    }
}

public enum GatewayStatus: Sendable, Equatable {
    case up(uptime: TimeInterval?)
    case down
    case unknown
}

public struct GraphCounts: Sendable, Equatable { public var recalls = 0, denials = 0 }

public enum RightNowKind: Sendable, CaseIterable { case pulse, session, build, cron, helpers, stalePulse, auto, idle }

public struct RightNow: Sendable, Equatable {
    public var title: String
    public var detail: String?
    public var since: Date?
    public var progress: Double?
    public var stepText: String?
    public var eta: String?
    public var dimmed: Bool
    public var kind: RightNowKind
    /// Live session ids behind a session/helpers card (elapsed time comes from `LiveTracker`).
    public var liveIDs: [String] = []
    /// Small secondary line (the companion plugin's label when a manual pulse is also fresh).
    public var secondary: String? = nil
    /// "+N more" pill (companion plugin reports several sessions).
    public var extraSessions: Int = 0
    /// "n/total" for the details drawer.
    public var stepRaw: String? = nil
    public var updatedAt: Date? = nil
    /// Safe tool label for the drawer (auto source only).
    public var activity: String? = nil
}

public struct Derived: Sendable, Equatable {
    public var state: PulseState
    public var rightNow: RightNow
    public var subtitle: String?
}

public struct Snapshot: Sendable {
    public var generatedAt: Date
    public var hermesFound: Bool
    public var db: Source<DBData>
    public var cron: Source<CronSummary>
    public var processes: Source<[BGProcess]>
    public var pulse: PulseNote?
    public var auto: AutoPulse?
    public var builds: [ClaudeBuild]
    public var gateway: GatewayStatus
    public var graph: Source<GraphCounts>
    public var lockedCount: Int?
    public var spend: Spend
    public var derived: Derived
    /// The optional `notes/pulse_billing.json` (nil when missing or unreadable).
    public var billing: BillingFile? = nil
    public var billingDisplay: BillingDisplay = .dollars
    /// Hourly plan usage samples per window id (`[[hourStartEpoch, maxPercent]]`), for the weekly chart.
    public var planHistory: [String: [[Double]]] = [:]
    public var liveSessions: [LiveSession] { db.value?.live ?? [] }
    /// Live non-helper chat sessions (count only, used for "interrupts N live chat(s)").
    public var liveChatCount: Int { liveSessions.filter { !$0.isSubagent }.count }
    public var model: String? { db.value?.latestModel }

    /// Same content apart from `generatedAt`: lets the model skip assigning (and re-rendering) an unchanged snapshot.
    public func sameContent(as o: Snapshot) -> Bool {
        hermesFound == o.hermesFound && db == o.db && cron == o.cron && Self.sameProcesses(processes, o.processes) && pulse == o.pulse
            && auto == o.auto && builds.map(\.id) == o.builds.map(\.id) && builds.map(\.label) == o.builds.map(\.label)
            && Self.gatewayKey(gateway) == Self.gatewayKey(o.gateway) && graph == o.graph && lockedCount == o.lockedCount
            && spend == o.spend && Self.derivedKey(derived) == Self.derivedKey(o.derived)
            && billing == o.billing && Self.billingKey(billingDisplay) == Self.billingKey(o.billingDisplay) && planHistory == o.planHistory
    }

    /// The "as of 40m ago" text moves with the clock; only percentages, mode, reset and dimmed flags count as new content.
    private static func billingKey(_ d: BillingDisplay) -> BillingDisplay {
        guard case .plan(var p) = d else { return d }
        p.windows = p.windows.map { var v = $0; v.ageText = nil; return v }
        return .plan(p)
    }

    /// Elapsed times tick every poll; only a change of the set of processes or of their status counts as new content.
    private static func sameProcesses(_ a: Source<[BGProcess]>, _ b: Source<[BGProcess]>) -> Bool {
        switch (a, b) {
        case (.ok(let x), .ok(let y)): return x.map { [$0.name, $0.status ?? ""] } == y.map { [$0.name, $0.status ?? ""] }
        default: return a == b
        }
    }

    /// Uptime ticks every poll; only up/down and the "restarted in the last 60 s" window matter.
    private static func gatewayKey(_ g: GatewayStatus) -> Int {
        switch g {
        case .up(let u): (u ?? 1e9) < 60 ? 1 : 0
        case .down: 2
        case .unknown: 3
        }
    }

    /// A running build's `since` moves with the clock; everything else compares exactly.
    private static func derivedKey(_ d: Derived) -> Derived {
        var d = d
        if d.rightNow.kind == .build { d.rightNow.since = nil }
        return d
    }
}
