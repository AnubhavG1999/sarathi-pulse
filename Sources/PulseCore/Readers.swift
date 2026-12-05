import Foundation

// MARK: cron

public func readCron(_ url: URL, now: Date) -> Source<CronSummary> {
    let obj: Any
    switch loadJSONFile(url) { case .ok(let o): obj = o; case .noData: return .noData; case .error(let e): return .error(e) }
    let raw: [Any]
    if let a = obj as? [Any] { raw = a }
    else if let d = obj as? JSONDict, let a = d["jobs"] as? [Any] { raw = a }
    else { return .error("unexpected shape") }

    let jobs: [CronJob] = raw.compactMap { e in
        guard let d = e as? JSONDict else { return nil }
        return CronJob(name: Sanitizer.safeLine(d.str(for: ["name", "id"]) ?? "job", max: 32),
                       schedule: scheduleText(d["schedule"]),
                       enabled: d.bool(for: ["enabled"]) ?? true,
                       state: d.str(for: ["state"]),
                       nextRun: d.date(for: ["next_run_at"]), lastRun: d.date(for: ["last_run_at"]),
                       lastStatus: d.str(for: ["last_status"]))
    }
    let enabled = jobs.filter(\.enabled)
    let running = enabled.filter { j in
        guard !j.isEvery, let l = j.lastRun else { return false }
        let age = now.timeIntervalSince(l); return age >= 0 && age <= 60
    }
    let coming = enabled.filter { ($0.state ?? "scheduled") == "scheduled" && !$0.isEvery && ($0.nextRun ?? .distantPast) > now }
        .sorted { ($0.nextRun ?? .distantFuture) < ($1.nextRun ?? .distantFuture) }
    let failed = enabled.filter { $0.lastStatus == "error" }
    let recent = failed.filter { j in j.lastRun.map { now.timeIntervalSince($0) <= 7200 } ?? false }
    let every = enabled.filter(\.isEvery)
    return .ok(CronSummary(comingUp: Array(coming.prefix(3)), runningNow: running, failed: failed, recentFailures: recent,
                           everyCount: every.count, everyFailed: every.filter { $0.lastStatus == "error" }.count))
}

private func scheduleText(_ v: Any?) -> String {
    if let s = v as? String { return s }
    if let d = v as? JSONDict { return d.str(for: ["expr", "display", "cron", "kind"]) ?? "" }
    return ""
}

// MARK: processes.json

/// A timestamp more than this far in the future (clock skew, a writer bug) is ignored rather than counted as fresh.
public let maxFutureSkew: TimeInterval = 120

/// How far a registry entry's `started_at` may be from the kernel start time of its pid before the pid counts as reused.
public let pidStartTolerance: TimeInterval = 5

/// Keys whose presence marks a `processes.json` entry as finished, whatever its `status` says.
func hasTerminalMarker(_ d: JSONDict) -> Bool {
    if d.bool(for: ["exited"]) == true { return true }
    if d.num(for: ["exit_code"]) != nil { return true }
    if d.date(for: ["finished_at"]) != nil { return true }
    return false
}

/// Liveness of a registry entry's pid: alive (see `jobIsAlive`) and, when `started_at` is known and the kernel start
/// time can be read, started within `pidStartTolerance` of it. Otherwise the pid was reused by another process.
func registryPIDRunning(_ pid: Int32, started: Date?, isAlive: (Int32) -> Bool, startTime: (Int32) -> Date?) -> Bool {
    guard isAlive(pid) else { return false }
    guard let started, let actual = startTime(pid) else { return true }
    return abs(actual.timeIntervalSince(started)) <= pidStartTolerance
}

/// Every unfinished entry, uncapped (the Helpers list caps with `BGProcess.displayed`). A running entry whose command is
/// a shell wrapper (`bash build.sh`, `sh -c ...`, `cd x && bash run.sh`) is kept under the generic name "script" so it
/// still counts as Working; a wrapper that is not running is dropped, as before.
public func readProcesses(_ url: URL, now: Date, isAlive: (Int32) -> Bool = jobIsAlive,
                          startTime: (Int32) -> Date? = ProcessScanner.startTime) -> Source<[BGProcess]> {
    let obj: Any
    switch loadJSONFile(url) { case .ok(let o): obj = o; case .noData: return .noData; case .error(let e): return .error(e) }
    guard let arr = obj as? [Any] else { return .error("unexpected shape") }
    let terminal: Set<String> = ["exited", "finished", "completed", "done", "failed", "killed", "stopped", "dead", "error"]
    var out: [BGProcess] = []
    for e in arr {
        var command: String?, start: Date?, status: String?
        if let s = e as? String { command = s }
        else if let d = e as? JSONDict {
            if hasTerminalMarker(d) { continue }
            command = d.str(for: ["command", "cmd"]) ?? (d["argv"] as? [Any])?.first as? String
            start = d.date(for: ["started_at", "start_time", "started", "created_at"])
            status = d.str(for: ["status", "state"])
            if status == nil, let pid = d.num(for: ["pid"]), pid > 0, pid < 4_000_000 {
                status = registryPIDRunning(Int32(pid), started: start, isAlive: isAlive, startTime: startTime) ? "running" : "exited"
            }
        }
        guard let command else { continue }
        guard !terminal.contains(status?.lowercased() ?? "") else { continue }
        let wrapper = Sanitizer.isShellWrapper(command)
        let name = wrapper ? "script" : Sanitizer.safeProcessName(Sanitizer.effectiveCommand(command)) ?? "process"
        let p = BGProcess(name: name, elapsed: start.map { max(0, now.timeIntervalSince($0)) }, status: status)
        if wrapper && !p.isRunning { continue }
        out.append(p)
    }
    return .ok(out)
}

/// Gateway liveness: EPERM counts as alive (the pid exists).
public func defaultIsAlive(_ pid: Int32) -> Bool { kill(pid, 0) == 0 || errno == EPERM }

/// Background-job liveness: the user can signal a job they started, so EPERM means the pid now belongs to another
/// user's process and the job is gone.
public func jobIsAlive(_ pid: Int32) -> Bool { kill(pid, 0) == 0 }

/// A session's last activity counts as live when it is at most 90 s old and at most `maxFutureSkew` in the future.
public func isLiveActivity(_ last: Date, now: Date) -> Bool {
    let age = now.timeIntervalSince(last)
    return age <= 90 && age >= -maxFutureSkew
}

// MARK: pulse.json

/// nil when the file is missing or garbled, `now` is missing or empty after trimming, or `updated_at` is more than
/// 2 hours old or more than `maxFutureSkew` in the future.
public func readPulseNote(_ url: URL, now: Date) -> PulseNote? {
    guard case .ok(let obj) = loadJSONFile(url), let d = obj as? JSONDict, let raw = d.str(for: ["now"]) else { return nil }
    let title = Sanitizer.safeLine(raw, max: 60)
    guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    let updated = d.date(for: ["updated_at"]) ?? FileStamp.of(url).map { Date(timeIntervalSince1970: $0.mtime) }
    guard let updated else { return nil }
    let age = now.timeIntervalSince(updated)
    guard age <= 7200, age >= -maxFutureSkew else { return nil }
    var step: (Int, Int)?
    if let s = d.str(for: ["step"]) {
        let p = s.split(separator: "/").map { Int($0.trimmingCharacters(in: .whitespaces)) }
        if p.count == 2, let n = p[0], let t = p[1], t > 0, n >= 0, n <= t { step = (n, t) }
    }
    // An empty `detail` is no detail, so a stale card reads "Last update <now>", never "Last update ".
    let detail = d.str(for: ["detail"]).map { Sanitizer.safeLine($0, max: 80) }
        .flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
    return PulseNote(now: title, detail: detail,
                     startedAt: d.date(for: ["started_at"]), step: step,
                     eta: d.str(for: ["eta"]).map { Sanitizer.safeLine($0, max: 20) }, updatedAt: updated, fresh: age <= 900)
}

// MARK: locked.json

public func readLockedCount(_ url: URL) -> Int? {
    guard case .ok(let obj) = loadJSONFile(url) else { return nil }
    if let a = obj as? [Any] { return a.count }
    if let d = obj as? JSONDict { return d.count }
    return nil
}

// MARK: graph log

public struct GraphLogTailer: Sendable {
    private var inode: UInt64 = 0
    private var offset: UInt64 = 0
    private var day: Date?
    private var recalls = 0
    private var denials = 0
    public init() {}

    public mutating func poll(_ url: URL, now: Date, calendar: Calendar = .current) -> Source<GraphCounts> {
        guard let st = FileStamp.of(url) else { reset(); return .noData }
        let today = calendar.startOfDay(for: now)
        if st.inode != inode || UInt64(st.size) < offset || day != today { reset() }
        inode = st.inode; day = today
        let mtimeToday = calendar.isDate(Date(timeIntervalSince1970: st.mtime), inSameDayAs: now)
        guard let fh = try? FileHandle(forReadingFrom: url) else { return .error("unreadable") }
        defer { try? fh.close() }
        let cap: UInt64 = 1_048_576
        var dropFirst = false
        if offset == 0, UInt64(st.size) > cap { offset = UInt64(st.size) - cap; dropFirst = true }
        guard (try? fh.seek(toOffset: offset)) != nil else { return .error("read failed") }
        // `read` returns nil at EOF (nothing new since the last poll): that is not an error.
        var data = (try? fh.read(upToCount: Int(cap))) ?? Data()
        // consume complete lines only
        guard let lastNL = data.lastIndex(of: 0x0A) else { return counts() }
        data = data.prefix(through: lastNL)
        offset += UInt64(data.count)
        var lines = data.split(separator: 0x0A, omittingEmptySubsequences: true)
        if dropFirst, !lines.isEmpty { lines.removeFirst() }
        for line in lines where line.count <= 65_536 {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line)) as? JSONDict, let ev = o.str(for: ["event"]) else { continue }
            guard ev == "recall" || ev == "recall_denied" else { continue }
            let when = o.date(for: ["ts", "time", "timestamp", "at"])
            let isToday = when.map { calendar.isDate($0, inSameDayAs: now) } ?? mtimeToday
            guard isToday else { continue }
            if ev == "recall" { recalls += 1 } else { denials += 1 }
        }
        return counts()
    }

    private func counts() -> Source<GraphCounts> { .ok(GraphCounts(recalls: recalls, denials: denials)) }
    private mutating func reset() { inode = 0; offset = 0; recalls = 0; denials = 0 }
}
