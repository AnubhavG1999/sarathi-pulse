import Foundation

/// One session's cumulative cost as stored in state.db (one total per session, attributed there by started_at).
public struct SessionCost: Sendable, Equatable {
    public var id: String
    public var startedAt: Date
    public var cost: Double
    /// Cumulative tokens of the session (input, output, cache read, cache write).
    public var tokens: TokenTotals
    public init(id: String, startedAt: Date, cost: Double, tokens: TokenTotals = TokenTotals()) {
        self.id = id; self.startedAt = startedAt; self.cost = cost; self.tokens = tokens
    }
}

/// Persisted history (spend.json). Holds only day keys, spend numbers and hashed/truncated session ids; no text from sessions.
public struct SpendLedgerState: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var c: Double   // last seen cumulative cost
        public var d: String   // day key when last seen
        public var t: [Double]?   // last seen cumulative tokens [input, output, cacheRead, cacheWrite]; nil in v1 files
        public init(c: Double, d: String, t: [Double]? = nil) { self.c = c; self.d = d; self.t = t }
    }
    public static let currentVersion = 2
    public var version = SpendLedgerState.currentVersion
    public var dayKey = ""
    public var baselineTotal = 0.0    // sum of all sessions at the first sample of `dayKey`
    public var lastTotal = 0.0        // sum of all sessions at the last sample
    public var lastSampleAt = 0.0     // epoch seconds; 0 = never sampled
    public var partialSince: Double?  // set when today's number only counts since this moment
    public var sessions: [String: Entry] = [:]
    public var days: [String: Double] = [:]
    /// Tokens attributed per day, [input, output, cacheRead, cacheWrite] (same delta mechanism as `days`).
    public var tokenDays: [String: [Double]] = [:]
    public init() {}

    // v1 files have no `tokenDays` / `Entry.t`: decode them leniently and upgrade the version.
    private enum CodingKeys: String, CodingKey { case version, dayKey, baselineTotal, lastTotal, lastSampleAt, partialSince, sessions, days, tokenDays }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        dayKey = try c.decodeIfPresent(String.self, forKey: .dayKey) ?? ""
        baselineTotal = try c.decodeIfPresent(Double.self, forKey: .baselineTotal) ?? 0
        lastTotal = try c.decodeIfPresent(Double.self, forKey: .lastTotal) ?? 0
        lastSampleAt = try c.decodeIfPresent(Double.self, forKey: .lastSampleAt) ?? 0
        partialSince = try c.decodeIfPresent(Double.self, forKey: .partialSince)
        sessions = try c.decodeIfPresent([String: Entry].self, forKey: .sessions) ?? [:]
        days = try c.decodeIfPresent([String: Double].self, forKey: .days) ?? [:]
        tokenDays = try c.decodeIfPresent([String: [Double]].self, forKey: .tokenDays) ?? [:]
        version = SpendLedgerState.currentVersion
    }
}

extension TokenTotals {
    var vector: [Double] { [input, output, cacheRead, cacheWrite].map { $0.isFinite && $0 > 0 ? $0 : 0 } }
    init(vector v: [Double]) { self.init(input: v[0], output: v[1], cacheRead: v[2], cacheWrite: v[3]) }
}

/// Pure attribution of cumulative per-session costs to days.
///
/// Every increase of a session's cumulative cost is attributed to the day it was observed. A session seen for the first time
/// counts fully (on its `started_at` day) when it started today, or since the previous sample; on the very first run all
/// sessions of the last 7 days fall back to `started_at` attribution, but cost of sessions that started before today is
/// only counted from the next increase on (hence "partial"). Deltas are clamped at >= 0.
public enum SpendLedger {
    public static let keepDays = 14

    public static func dayKey(_ d: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// FNV-1a 64 bit, 12 hex chars: stable, not reversible to the session id.
    public static func hashID(_ s: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return String(String(h, radix: 16).suffix(12))
    }

    public static func update(_ prev: SpendLedgerState, sessions: [SessionCost], now: Date, calendar: Calendar) -> SpendLedgerState {
        var s = prev
        let todayKey = dayKey(now, calendar: calendar)
        let todayStart = calendar.startOfDay(for: now)
        let nowT = now.timeIntervalSince1970
        let first = s.lastSampleAt <= 0
        let lastSample = min(s.lastSampleAt, nowT)       // clock moved backwards: never trust a future sample
        // The sample that straddles a rollover belongs to the old day.
        let obsKey = (first || s.dayKey.isEmpty || s.dayKey > todayKey) ? todayKey : s.dayKey
        let windowStart = calendar.date(byAdding: .day, value: -6, to: todayStart) ?? todayStart
        var seen = Set<String>()
        var total = 0.0
        var sawOldCost = false

        for r in sessions {
            let cost = (r.cost.isFinite && r.cost > 0) ? r.cost : 0
            total += cost
            let h = hashID(r.id)
            seen.insert(h)
            let tok = r.tokens.vector
            let started = r.startedAt
            let startedKey = dayKey(started, calendar: calendar)
            // A session counts fully when it started today (or since the previous sample); on the first run, within the window.
            let countsNew = started >= todayStart || (first ? started >= windowStart : started.timeIntervalSince1970 > lastSample)
            if let e = s.sessions[h] {
                let delta = max(0, cost - e.c)
                if delta > 0 { s.days[obsKey, default: 0] += delta }
                if let old = e.t, old.count == 4 {
                    let d = (0..<4).map { max(0, tok[$0] - old[$0]) }
                    if d.contains(where: { $0 > 0 }) { addTokens(&s, obsKey, d) }
                } else if started >= todayStart || started.timeIntervalSince1970 > lastSample {
                    addTokens(&s, startedKey, tok)   // v1 file: no token baseline yet; sessions born since count fully
                }
            } else {
                if countsNew, cost > 0 { s.days[startedKey, default: 0] += cost }
                if countsNew { addTokens(&s, startedKey, tok) }
                if first, started < todayStart, cost > 0 { sawOldCost = true }
            }
            s.sessions[h] = SpendLedgerState.Entry(c: cost, d: todayKey, t: tok)
        }

        let rolled = !first && s.dayKey != todayKey
        if first {
            s.baselineTotal = total
            s.partialSince = sawOldCost ? nowT : nil
        } else if rolled {
            s.baselineTotal = total
            // Off across midnight: whatever grew while we were not looking was not counted.
            s.partialSince = (nowT - lastSample) > 600 ? nowT : nil
        }
        s.dayKey = todayKey
        s.lastTotal = total
        s.lastSampleAt = nowT

        // Bounded size: forget sessions not seen for keepDays and old day entries.
        if let cutoff = calendar.date(byAdding: .day, value: -keepDays, to: todayStart) {
            let cutKey = dayKey(cutoff, calendar: calendar)
            s.sessions = s.sessions.filter { seen.contains($0.key) || $0.value.d >= cutKey }
            s.days = s.days.filter { $0.key >= cutKey }
            s.tokenDays = s.tokenDays.filter { $0.key >= cutKey }
        }
        return s
    }

    private static func addTokens(_ s: inout SpendLedgerState, _ key: String, _ v: [Double]) {
        var cur = s.tokenDays[key] ?? [0, 0, 0, 0]
        for i in 0..<4 { cur[i] += v[i] }
        s.tokenDays[key] = cur
    }

    /// Seven days ending today (oldest first) from the ledger; today's tokens come from the same delta attribution.
    public static func spend(_ s: SpendLedgerState, now: Date, calendar: Calendar) -> Spend {
        let tokens = TokenTotals(vector: s.tokenDays[dayKey(now, calendar: calendar)] ?? [0, 0, 0, 0])
        let today = calendar.startOfDay(for: now)
        let days: [DayCost] = (0..<7).reversed().compactMap { back in
            calendar.date(byAdding: .day, value: -back, to: today).map { DayCost(day: $0, cost: s.days[dayKey($0, calendar: calendar)] ?? 0) }
        }
        let partial = (s.partialSince.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil })
            .flatMap { calendar.isDate($0, inSameDayAs: now) ? $0 : nil }
        return Spend(days: days, today: days.last?.cost ?? 0, todayTokens: tokens, partialSince: partial)
    }
}

/// spend.json on disk (mode 0600, created atomically). Unreadable or corrupt files simply start a fresh history.
public struct SpendHistoryStore: Sendable {
    public let url: URL
    public init(url: URL) { self.url = url }

    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/SarathiPulse/spend.json")
    }

    public func load() -> SpendLedgerState {
        guard let data = try? Data(contentsOf: url),
              let st = try? JSONDecoder().decode(SpendLedgerState.self, from: data), st.version == SpendLedgerState.currentVersion else { return SpendLedgerState() }
        return st
    }

    @discardableResult
    public func save(_ state: SpendLedgerState) -> Bool {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
            let data = try enc.encode(state)
            let tmp = dir.appendingPathComponent(".spend.json.\(UInt32.random(in: 0...UInt32.max)).tmp")
            guard fm.createFile(atPath: tmp.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return false }
            if rename(tmp.path, url.path) != 0 { try? fm.removeItem(at: tmp); return false }
            Self.prune(directory: dir, keeping: url)
            return true
        } catch { return false }
    }
}

/// What the spend numbers look like, with or without the optional daily budget.
public struct SpendPresentation: Equatable, Sendable {
    public enum Level: Sendable { case normal, amber, red }
    public var amount: String
    /// " / $8" next to the amount; nil when the budget is hidden.
    public var budgetSuffix: String?
    public var level: Level
    public var overBudget: Bool { level != .normal }

    public static func budgetText(_ budget: Double) -> String {
        budget == budget.rounded() ? "$\(Int(budget))" : String(format: "$%.2f", budget)
    }

    public static func make(today: Double, budget: Double, showBudget: Bool) -> SpendPresentation {
        let level: Level = !showBudget || !(budget > 0) ? .normal : (today >= 1.25 * budget ? .red : (today >= budget ? .amber : .normal))
        return SpendPresentation(amount: Fmt.money(today), budgetSuffix: showBudget ? " / \(budgetText(budget))" : nil, level: level)
    }

    /// Tooltip for the menu bar spend text.
    public static func menuBarTooltip(partialSince: Date?, calendar: Calendar = .current, locale: Locale = .current) -> String {
        var t = "Sarathi's API spend today (chat, helpers, scheduled jobs). Claude Code builds are not included."
        if let p = partialSince {
            let f = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).hour().minute()
            t += " (counted since \(p.formatted(f)))"
        }
        return t
    }
}

/// Colour tone of the menu bar status dot.
public enum IconTone: Int, Sendable, CaseIterable { case green, amber, red }

public struct MenuBarIconSpec: Equatable, Hashable, Sendable {
    public var shape: PulseState
    public var tone: IconTone
    public init(shape: PulseState, tone: IconTone) { self.shape = shape; self.tone = tone }
}

public enum MenuBarStatus {
    public static let restartWindow: TimeInterval = 60

    /// Red for problem, amber for over budget (only when the budget is shown) or a gateway restarted within 60 s, green otherwise.
    public static func spec(state: PulseState, hermesFound: Bool, gateway: GatewayStatus, today: Double, budget: Double, showBudget: Bool) -> MenuBarIconSpec {
        guard hermesFound else { return MenuBarIconSpec(shape: .idle, tone: .green) }
        if state == .problem { return MenuBarIconSpec(shape: .problem, tone: .red) }
        return MenuBarIconSpec(shape: state, tone: attention(gateway: gateway, today: today, budget: budget, showBudget: showBudget) ? .amber : .green)
    }

    public static func attention(gateway: GatewayStatus, today: Double, budget: Double, showBudget: Bool) -> Bool {
        if showBudget, budget > 0, today >= budget { return true }
        if case .up(let u?) = gateway, u >= 0, u < restartWindow { return true }
        return false
    }
}

/// Refresh cadence: panel open 1.5 s; closed 5 s, or 2 s while a session is live.
public enum PollPolicy {
    public static func interval(panelOpen: Bool, live: Bool) -> TimeInterval { panelOpen ? 1.5 : (live ? 2 : 5) }
}
