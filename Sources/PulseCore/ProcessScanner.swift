import Foundation
import Darwin

public struct PSRow: Sendable, Equatable {
    public var pid: Int32
    public var elapsed: TimeInterval
    public var command: String
}

public enum ProcessScanner {
    public static func parseETime(_ s: String) -> TimeInterval? {
        var rest = s.trimmingCharacters(in: .whitespaces)
        var days = 0.0
        if let dash = rest.firstIndex(of: "-") {
            guard let d = Double(rest[rest.startIndex..<dash]) else { return nil }
            days = d; rest = String(rest[rest.index(after: dash)...])
        }
        let parts = rest.split(separator: ":").map { Double($0) }
        guard (2...3).contains(parts.count), !parts.contains(where: { $0 == nil }) else { return nil }
        let v = parts.compactMap { $0 }
        let secs = v.count == 3 ? v[0] * 3600 + v[1] * 60 + v[2] : v[0] * 60 + v[1]
        return days * 86400 + secs
    }

    /// Parses `ps -axo pid=,etime=,command=` output.
    public static func parsePS(_ text: String) -> [PSRow] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard parts.count == 3, let pid = Int32(parts[0]), let et = parseETime(String(parts[1])) else { return nil }
            return PSRow(pid: pid, elapsed: et, command: String(parts[2]))
        }
    }

    /// Cheap byte search (no Foundation, no regex): most process lines can be rejected with this alone.
    static func containsASCII(_ hay: String, _ needle: StaticString) -> Bool {
        let n = needle.utf8CodeUnitCount
        return needle.withUTF8Buffer { nd in
            var hay = hay
            return hay.withUTF8 { h in
                guard h.count >= n else { return false }
                var i = 0
                while i + n <= h.count {
                    if h[i] == nd[0] {
                        var j = 1
                        while j < n, h[i + j] == nd[j] { j += 1 }
                        if j == n { return true }
                    }
                    i += 1
                }
                return false
            }
        }
    }

    public static func isClaudeBuild(_ r: PSRow, selfPID: Int32) -> Bool {
        // Both ways of matching below need the text "claude" in the command line.
        guard containsASCII(r.command, "claude") else { return false }
        if r.pid == selfPID || r.command.contains(".app/Contents/") { return false }
        let eff = Sanitizer.effectiveCommand(r.command)
        let base = Sanitizer.basename(eff)
        if base == "ps" || Sanitizer.isShellWrapper(r.command) { return false }
        return base == "claude" || eff.contains("@anthropic-ai/claude-code")
    }

    public static func builds(from rows: [PSRow], selfPID: Int32, home: String,
                              cwd: (Int32) -> String? = ProcessScanner.cwd) -> [ClaudeBuild] {
        rows.filter { isClaudeBuild($0, selfPID: selfPID) }.map { r in
            ClaudeBuild(id: r.pid, elapsed: r.elapsed, label: cwd(r.pid).map { deriveBuildLabel(cwd: $0, home: home) } ?? "Claude Code build")
        }.sorted { $0.elapsed > $1.elapsed }
    }

    public static func cwd(_ pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafePointer(to: &info.pvi_cdir.vip_path) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
        return path.isEmpty ? nil : path
    }

    public static func deriveBuildLabel(cwd: String, home: String) -> String {
        let norm = { (s: String) in s.count > 1 && s.hasSuffix("/") ? String(s.dropLast()) : s }
        let c = norm(cwd), h = norm(home)
        if c == h { return "home" }
        let comps = c.split(separator: "/").map(String.init)
        guard let last = comps.last else { return "Claude Code build" }
        let generic: Set<String> = ["src", "app", "apps", "packages", "tmp", "scratch", "build", "worktree", "worktrees"]
        let hexLike = last.count >= 8 && last.allSatisfy { $0.isHexDigit || $0 == "-" }
        var label = last
        if (generic.contains(last.lowercased()) || hexLike), comps.count >= 2 { label = comps[comps.count - 2] + "/" + last }
        return label.count > 28 ? String(label.prefix(27)) + "…" : label
    }

    /// Parsed `gateway.pid`: either a plain integer or a JSON object `{"pid": N, "kind": "hermes-gateway", ...}`.
    public struct PIDFile: Sendable, Equatable {
        public var pid: Int32
        public var modified: Date?
    }

    public static let gatewayKind = "hermes-gateway"
    /// A process may only have started this long after the pid file was last written.
    public static let pidReuseSlack: TimeInterval = 120

    public static func readPIDFile(_ url: URL) -> PIDFile? {
        guard let s = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        let mtime = FileStamp.of(url).map { Date(timeIntervalSince1970: $0.mtime) }
        if let p = Int32(t), p > 0 { return PIDFile(pid: p, modified: mtime) }
        guard let d = (try? JSONSerialization.jsonObject(with: Data(t.utf8))) as? JSONDict,
              let p = d.num(for: ["pid"]), p > 0, p < 4_000_000 else { return nil }
        if let kind = d["kind"], (kind as? String) != gatewayKind { return nil }
        return PIDFile(pid: Int32(p), modified: mtime)
    }

    public static func readPID(_ url: URL) -> Int32? { readPIDFile(url)?.pid }

    /// Gateway liveness from `<root>/gateway.pid` (pid alive, listed by ps, and not a reused pid),
    /// falling back to optional process-name patterns.
    public static func gateway(pidFile: URL, rows: [PSRow], patterns: [String], now: Date = Date(),
                               isAlive: (Int32) -> Bool = defaultIsAlive) -> GatewayStatus {
        if let f = readPIDFile(pidFile), isAlive(f.pid), let row = rows.first(where: { $0.pid == f.pid }) {
            let started = now.addingTimeInterval(-row.elapsed)
            if let m = f.modified, started > m.addingTimeInterval(pidReuseSlack) { return .down }   // pid reused by a newer process
            return .up(uptime: row.elapsed)
        }
        let pats = patterns.map { $0.lowercased() }.filter { !$0.isEmpty }
        if !pats.isEmpty, let r = rows.first(where: { r in let c = r.command.lowercased(); return pats.allSatisfy { c.contains($0) } }) {
            return .up(uptime: r.elapsed)
        }
        return .down
    }

    // MARK: process list without spawning (libproc / sysctl)

    /// Kernel start time of `pid` (libproc), or nil when the process is gone or unreadable.
    public static func startTime(_ pid: Int32) -> Date? {
        var info = proc_bsdinfo()
        let sz = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard pid > 0, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, sz) == sz else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1_000_000)
    }

    /// `ps`-style elapsed time (`[[dd-]hh:]mm:ss`) so libproc rows go through the same parser as `ps` output.
    public static func formatETime(_ secs: TimeInterval) -> String {
        let t = max(0, Int(secs)); let d = t / 86400, h = t % 86400 / 3600, m = t % 3600 / 60, s = t % 60
        let two = { (n: Int) in n < 10 ? "0\(n)" : "\(n)" }
        if d > 0 { return "\(d)-\(two(h)):\(two(m)):\(two(s))" }
        return h > 0 ? "\(two(h)):\(two(m)):\(two(s))" : "\(two(m)):\(two(s))"
    }

    /// Argument vector from a KERN_PROCARGS2 buffer: argc (Int32), exec path, NUL padding, then argc NUL-terminated strings.
    public static func parseProcArgs(_ buf: [UInt8]) -> String? {
        guard buf.count > 4 else { return nil }
        let argc = Int(buf[0]) | Int(buf[1]) << 8 | Int(buf[2]) << 16 | Int(buf[3]) << 24
        var i = 4
        while i < buf.count, buf[i] != 0 { i += 1 }          // exec path
        while i < buf.count, buf[i] == 0 { i += 1 }          // padding
        var args: [String] = []
        while args.count < argc, i < buf.count {
            var j = i
            while j < buf.count, buf[j] != 0 { j += 1 }
            args.append(String(decoding: buf[i..<j], as: UTF8.self))
            i = j + 1
        }
        return args.isEmpty ? nil : args.joined(separator: " ")
    }

    static func commandLine(pid: Int32) -> String? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return nil }
        return parseProcArgs(Array(buf[0..<size]))
    }

    /// All processes with pid, elapsed time (from the kernel start time) and command line. No fork/exec.
    public static func listProcesses(now: Date = Date()) -> [PSRow] {
        let n = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard n > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(n) / MemoryLayout<pid_t>.size + 16)
        let got = proc_listpids(UInt32(PROC_ALL_PIDS), 0, &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard got > 0 else { return [] }
        var rows: [PSRow] = []
        let t = now.timeIntervalSince1970
        for pid in pids.prefix(Int(got) / MemoryLayout<pid_t>.size) where pid > 0 {
            var info = proc_bsdinfo()
            let sz = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, sz) == sz else { continue }
            let elapsed = max(0, t - TimeInterval(info.pbi_start_tvsec))
            var cmd = commandLine(pid: pid)
            if cmd == nil {
                var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
                if proc_pidpath(pid, &path, UInt32(path.count)) > 0 { cmd = String(cString: path) }
            }
            if cmd == nil {
                cmd = withUnsafePointer(to: &info.pbi_comm) { $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN)) { String(cString: $0) } }
            }
            guard let c = cmd, !c.isEmpty else { continue }
            rows.append(PSRow(pid: pid, elapsed: elapsed, command: c.replacingOccurrences(of: "\n", with: " ")))
        }
        return rows
    }

    /// Process list as `ps -axo pid=,etime=,command=` text built from libproc. Spawns /bin/ps only if libproc returns
    /// nothing, or when `SARATHI_PS_FALLBACK=1`.
    public static func runPS() async -> String? {
        if ProcessInfo.processInfo.environment["SARATHI_PS_FALLBACK"] != "1" {
            let rows = listProcesses()
            if !rows.isEmpty { return rows.map { "\($0.pid) \(formatETime($0.elapsed)) \($0.command)" }.joined(separator: "\n") }
        }
        return await spawnPS()
    }

    /// Fallback: runs `/bin/ps` with a 2 s watchdog. Reads output before waiting; never blocks the caller's thread pool.
    static func spawnPS() async -> String? {
        await withCheckedContinuation { (cont: CheckedContinuation<String?, Never>) in
            DispatchQueue.global(qos: .utility).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/bin/ps")
                p.arguments = ["-axo", "pid=,etime=,command="]
                let pipe = Pipe()
                p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
                do { try p.run() } catch { cont.resume(returning: nil); return }
                let wd = DispatchWorkItem { if p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + 2, execute: wd)
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                wd.cancel()
                cont.resume(returning: String(data: data, encoding: .utf8))
            }
        }
    }
}
