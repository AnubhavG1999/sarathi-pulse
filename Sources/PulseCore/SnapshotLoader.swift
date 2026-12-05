import Foundation

public struct LoaderPrefs: Sendable {
    public var gatewayPatterns: [String]
    /// Minimum gap between two /bin/ps scans (15 s while the panel is closed, 5 s while open).
    public var psInterval: TimeInterval
    public init(gatewayPatterns: [String] = [], psInterval: TimeInterval = 10) { self.gatewayPatterns = gatewayPatterns; self.psInterval = psInterval }
}

public actor SnapshotLoader {
    private let paths: HermesPaths
    private let calendar: Calendar
    private let psProvider: @Sendable () async -> String?
    private let cwdProvider: @Sendable (Int32) -> String?
    private let isAlive: @Sendable (Int32) -> Bool
    /// Liveness and kernel start time for `processes.json` pids (EPERM is not alive; reused pids are caught by start time).
    private let jobAlive: @Sendable (Int32) -> Bool
    private let startTime: @Sendable (Int32) -> Date?
    private let selfPID: Int32
    private let home: String
    private let store: SessionStore
    private var tailer = GraphLogTailer()
    /// File-backed reads (cron, graph log) are reused for up to `readGap` seconds while the file stamp is unchanged.
    static let readGap: TimeInterval = 10
    private var gated: [String: (stamp: FileStamp?, at: Date, value: Any)] = [:]
    private var psCache: (rows: [PSRow], at: Date)?
    private var dbErrorStreak = 0
    private let history: SpendHistoryStore?
    private var ledger: SpendLedgerState
    private var ledgerGen = -1
    private var ledgerDay = ""
    private var spendCache = Spend.empty
    private var lastSaved: SpendLedgerState?
    private var lastSaveAt = Date.distantPast
    private var planHistory: [String: [[Double]]] = [:]

    public init(paths: HermesPaths, calendar: Calendar = .current,
                ps: @escaping @Sendable () async -> String? = { await ProcessScanner.runPS() },
                cwd: @escaping @Sendable (Int32) -> String? = { ProcessScanner.cwd($0) },
                isAlive: @escaping @Sendable (Int32) -> Bool = { defaultIsAlive($0) },
                selfPID: Int32 = getpid(), home: String = NSHomeDirectory(),
                spendHistory: SpendHistoryStore? = nil, initialLedger: SpendLedgerState? = nil,
                jobAlive: @escaping @Sendable (Int32) -> Bool = { jobIsAlive($0) },
                startTime: @escaping @Sendable (Int32) -> Date? = { ProcessScanner.startTime($0) }) {
        self.paths = paths; self.calendar = calendar; self.psProvider = ps; self.cwdProvider = cwd
        self.isAlive = isAlive; self.selfPID = selfPID; self.home = home
        self.jobAlive = jobAlive; self.startTime = startTime
        self.store = SessionStore(url: paths.stateDB)
        // `initialLedger` is for previews only: it seeds the in-memory history and is never written anywhere.
        self.history = initialLedger == nil ? spendHistory : nil
        let loaded = initialLedger ?? spendHistory?.load() ?? SpendLedgerState()
        self.ledger = loaded
        self.lastSaved = loaded
        self.planHistory = loaded.planHours
    }

    public static func notFound(now: Date) -> Snapshot {
        let inputs = DeriverInputs(hermesFound: false, db: .noData, cron: .noData, processes: .noData, pulse: nil, builds: [], gateway: .unknown)
        return Snapshot(generatedAt: now, hermesFound: false, db: .noData, cron: .noData, processes: .noData, pulse: nil, auto: nil, builds: [],
                        gateway: .unknown, graph: .noData, lockedCount: nil, spend: .empty, derived: StateDeriver.derive(inputs, now: now))
    }

    public func load(now: Date, prefs: LoaderPrefs = LoaderPrefs()) async -> Snapshot {
        let found = paths.exists
        guard found else { return Self.notFound(now: now) }
        let db = store.read(now: now, calendar: calendar)
        dbErrorStreak = db.isError ? dbErrorStreak + 1 : 0
        let cron = gate("cron", paths.cronJobs, now: now) { readCron(paths.cronJobs, now: now) }
        let alive = isAlive
        let jAlive = self.jobAlive, jStart = self.startTime
        let procs = readProcesses(paths.processes, now: now, isAlive: { jAlive($0) }, startTime: { jStart($0) })
        let pulse = readPulseNote(paths.pulseNote, now: now)
        let auto = readAutoPulse(paths.pulseAuto, now: now)
        let graph = gate("graph", paths.graphLog, now: now) { tailer.poll(paths.graphLog, now: now, calendar: calendar) }
        let rows = await psRows(now: now, minGap: prefs.psInterval)
        let cwd = cwdProvider
        let builds = ProcessScanner.builds(from: rows, selfPID: selfPID, home: home, cwd: { cwd($0) })
        let gateway = ProcessScanner.gateway(pidFile: paths.gatewayPid, rows: rows, patterns: prefs.gatewayPatterns, now: now, isAlive: { alive($0) })
        // Stamp-gated like cron: one stat per poll while the file is unchanged.
        let billing = gate("billing", paths.billing, now: now) { readBilling(paths.billing) }
        let display = BillingDeriver.display(billing, now: now)
        // The bucket follows the display, except that a subscription file that only just went stale keeps the plan bucket.
        var spend = db.value.map { self.spend(for: $0, now: now, mode: BillingDeriver.attributionMode(billing, now: now)) } ?? Spend.empty
        // A no-op unless the writer fetched new plan usage.
        let recorded = SpendLedger.recordPlan(ledger, file: billing, now: now, calendar: calendar)
        if recorded.planLastFetch != ledger.planLastFetch {
            ledger = recorded
            planHistory = ledger.planHours
            if db.value != nil { spend = SpendLedger.spend(ledger, now: now, calendar: calendar); spendCache = spend }
            persistIfNeeded(now: now)
        }
        let inputs = DeriverInputs(hermesFound: true, db: db, cron: cron, processes: procs, pulse: pulse, builds: builds,
                                   gateway: gateway, dbErrorStreak: dbErrorStreak, auto: auto)
        return Snapshot(generatedAt: now, hermesFound: true, db: db, cron: cron, processes: procs, pulse: pulse, auto: auto, builds: builds,
                        gateway: gateway, graph: graph, lockedCount: readLockedCount(paths.locked), spend: spend,
                        derived: StateDeriver.derive(inputs, now: now), billing: billing, billingDisplay: display, planHistory: planHistory)
    }

    private func gate<T>(_ key: String, _ url: URL, now: Date, _ read: () -> T) -> T {
        let st = FileStamp.of(url)
        if let c = gated[key], c.stamp == st, let v = c.value as? T, now.timeIntervalSince(c.at) >= 0, now.timeIntervalSince(c.at) < Self.readGap { return v }
        let v = read()
        gated[key] = (st, now, v)
        return v
    }

    /// ps scan throttled to `minGap`.
    private func psRows(now: Date, minGap: TimeInterval) async -> [PSRow] {
        if let c = psCache, abs(now.timeIntervalSince(c.at)) < minGap { return c.rows }
        let rows = await psProvider().map(ProcessScanner.parsePS) ?? []
        psCache = (rows, now)
        return rows
    }

    /// Day attribution from deltas of the cumulative per-session totals; recomputed only when the db changed or the day rolled over.
    private func spend(for data: DBData, now: Date, mode: LedgerMode) -> Spend {
        let day = SpendLedger.dayKey(now, calendar: calendar)
        if data.generation != ledgerGen || day != ledgerDay {
            ledger = SpendLedger.update(ledger, sessions: data.sessionCosts, now: now, calendar: calendar, mode: mode)
            ledgerGen = data.generation; ledgerDay = day
            spendCache = SpendLedger.spend(ledger, now: now, calendar: calendar)
            persistIfNeeded(now: now)
        }
        return spendCache
    }

    private func persistIfNeeded(now: Date) {
        guard let history else { return }
        let l = lastSaved
        let changed = l == nil || l!.sessions != ledger.sessions || l!.days != ledger.days || l!.tokenDays != ledger.tokenDays || l!.dayKey != ledger.dayKey || l!.partialSince != ledger.partialSince
            || l!.modeDays != ledger.modeDays || l!.planHours != ledger.planHours || l!.planLastFetch != ledger.planLastFetch
        guard changed || now.timeIntervalSince(lastSaveAt) > 600 else { return }
        if history.save(ledger) { lastSaved = ledger; lastSaveAt = now }
    }
}
