import Foundation
import Observation

public struct LaunchSpec: Sendable, Equatable {
    public var executable: String
    public var arguments: [String]
    public var stdin: String
    public var path: String
    public var timeout: TimeInterval
}

public struct LaunchResult: Sendable, Equatable {
    public var exitCode: Int32
    public var stderr: String
    public var timedOut: Bool
    public init(exitCode: Int32, stderr: String = "", timedOut: Bool = false) { self.exitCode = exitCode; self.stderr = stderr; self.timedOut = timedOut }
}

public protocol ProcessLauncher: Sendable {
    func run(_ spec: LaunchSpec) async -> LaunchResult
}

/// Decides whether the real launcher may be used: only for exactly `$HOME/.hermes` with no override anywhere.
public enum LauncherPolicy {
    public static func useRealLauncher(rootOverride: String?, env: [String: String], home: String, resolvedRoot: String) -> Bool {
        if let o = rootOverride, !o.isEmpty { return false }
        if let e = env["HERMES_ROOT"], !e.isEmpty { return false }
        return URL(fileURLWithPath: resolvedRoot).standardizedFileURL.path == URL(fileURLWithPath: home).appendingPathComponent(".hermes").standardizedFileURL.path
    }
}

/// Real launcher: Process + terminationHandler (never blocks). stdout goes to the null device, stderr is read to EOF
/// (first 4 KB kept), stdin is fed then closed, watchdog sends SIGTERM then SIGKILL after 5 s.
public struct SystemLauncher: ProcessLauncher {
    public init() {}
    public static let stderrCap = 4096
    public static let killGrace: TimeInterval = 5

    /// Child environment: parent's env with PATH replaced, HERMES_ROOT removed and HERMES_HOME pinned to `$HOME/.hermes`
    /// (the only root the real launcher is allowed for), so a polluted parent environment never reaches hermes.
    public static func childEnvironment(base: [String: String], path: String, home: String = NSHomeDirectory()) -> [String: String] {
        var env = base
        env["PATH"] = path
        env.removeValue(forKey: "HERMES_ROOT")
        env["HERMES_HOME"] = home + "/.hermes"
        return env
    }

    private final class Box: @unchecked Sendable {
        let lock = NSLock(); var timedOut = false
    }
    public func run(_ spec: LaunchSpec) async -> LaunchResult {
        await withCheckedContinuation { (cont: CheckedContinuation<LaunchResult, Never>) in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: spec.executable)
            p.arguments = spec.arguments
            p.environment = Self.childEnvironment(base: ProcessInfo.processInfo.environment, path: spec.path)
            // stderr goes to a temp file (not a pipe) so a long-lived descendant never gets EPIPE; read <= 4 KB after exit.
            let errURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sarathipulse-\(UUID().uuidString).err")
            guard FileManager.default.createFile(atPath: errURL.path, contents: nil, attributes: [.posixPermissions: 0o600]),
                  let errW = try? FileHandle(forWritingTo: errURL) else {
                cont.resume(returning: LaunchResult(exitCode: 127, stderr: "could not start hermes")); return
            }
            let inPipe = Pipe()
            _ = fcntl(inPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            p.standardInput = inPipe; p.standardOutput = FileHandle.nullDevice; p.standardError = errW
            let box = Box()
            p.terminationHandler = { proc in
                let status = proc.terminationStatus
                DispatchQueue.global().async {
                    try? errW.close()
                    var e = ""
                    if let r = try? FileHandle(forReadingFrom: errURL) {
                        e = String(decoding: (try? r.read(upToCount: Self.stderrCap)) ?? Data(), as: UTF8.self)
                        try? r.close()
                    }
                    try? FileManager.default.removeItem(at: errURL)
                    box.lock.lock(); let t = box.timedOut; box.lock.unlock()
                    cont.resume(returning: LaunchResult(exitCode: status, stderr: e, timedOut: t))
                }
            }
            do { try p.run() } catch {
                try? errW.close(); try? FileManager.default.removeItem(at: errURL)
                cont.resume(returning: LaunchResult(exitCode: 127, stderr: "could not start hermes")); return
            }
            if !spec.stdin.isEmpty { try? inPipe.fileHandleForWriting.write(contentsOf: Data(spec.stdin.utf8)) }
            try? inPipe.fileHandleForWriting.close()
            let pid = p.processIdentifier
            DispatchQueue.global().asyncAfter(deadline: .now() + spec.timeout) {
                guard p.isRunning else { return }
                box.lock.lock(); box.timedOut = true; box.lock.unlock()
                p.terminate()
                DispatchQueue.global().asyncAfter(deadline: .now() + Self.killGrace) {
                    if p.isRunning { kill(pid, SIGKILL) }
                }
            }
        }
    }
}

final class Flag: @unchecked Sendable {
    private let lock = NSLock(); private var v = false
    func set() { lock.lock(); v = true; lock.unlock() }
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return v }
}

public enum HermesBinary {
    /// A regular, executable file (symlinks are followed: Homebrew installs symlinks).
    public static func defaultIsExecutable(_ path: String) -> Bool {
        let real = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: real, isDirectory: &isDir), !isDir.boolValue else { return false }
        return FileManager.default.isExecutableFile(atPath: real)
    }

    public static func inside(_ path: String, _ folder: String) -> Bool {
        let p = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
        let f = URL(fileURLWithPath: (folder as NSString).expandingTildeInPath).standardizedFileURL.resolvingSymlinksInPath().path
        return p == f || p.hasPrefix(f.hasSuffix("/") ? f : f + "/")
    }

    /// Order: UserDefaults hermesPath (last component exactly `hermes`, an executable regular file, not inside a chosen
    /// folder or HERMES_HOME), default install, homebrew, /usr/local, then `command -v hermes` via a login shell
    /// (only when `allowLoginShell`, i.e. the root is exactly `$HOME/.hermes`).
    /// `excludedFolders`: user-chosen folder and HERMES_HOME; the default `$HOME/.hermes` itself is never excluded.
    public static func resolve(configured: String?, home: String, excludedFolders: [String] = [], allowLoginShell: Bool = true,
                               isExecutable: (String) -> Bool = { defaultIsExecutable($0) },
                               which: () async -> String?) async -> String? {
        let std = URL(fileURLWithPath: home).appendingPathComponent(".hermes").standardizedFileURL.path
        let blocked = excludedFolders.filter { !$0.isEmpty && URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath).standardizedFileURL.path != std }
        func allowed(_ p: String) -> Bool {
            URL(fileURLWithPath: p).lastPathComponent == "hermes" && !blocked.contains { inside(p, $0) }
        }
        var candidates: [String] = []
        if let c = configured, !c.isEmpty { let e = (c as NSString).expandingTildeInPath; if allowed(e) { candidates.append(e) } }
        candidates += [home + "/.hermes/hermes-agent/.hermes/bin/hermes", "/opt/homebrew/bin/hermes", "/usr/local/bin/hermes"]
        if let hit = candidates.first(where: isExecutable) { return hit }
        if allowLoginShell, let w = await which(), allowed(w), isExecutable(w) { return w }
        return nil
    }

    public static func whichViaLoginShell() async -> String? {
        await withCheckedContinuation { (cont: CheckedContinuation<String?, Never>) in
            DispatchQueue.global(qos: .utility).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/bin/zsh")
                p.arguments = ["-lc", "command -v hermes"]
                let pipe = Pipe()
                p.standardOutput = pipe; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
                do { try p.run() } catch { cont.resume(returning: nil); return }
                let pid = p.processIdentifier
                let readH = pipe.fileHandleForReading
                let expired = Flag()
                // Watchdog: kill the shell and tell the reader to stop; the reader closes the handle (never blocks forever,
                // even if a background process from the login profile still holds the pipe open).
                let wd = DispatchWorkItem {
                    expired.set()
                    if p.isRunning { p.terminate(); DispatchQueue.global().asyncAfter(deadline: .now() + 2) { if p.isRunning { kill(pid, SIGKILL) } } }
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: wd)
                var data = Data()
                let fd = readH.fileDescriptor
                var buf = [UInt8](repeating: 0, count: 4096)
                while !expired.isSet && data.count < 65536 {
                    var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                    let n = poll(&pfd, 1, 100)
                    if n < 0 { if errno == EINTR { continue }; break }
                    if n == 0 { continue }
                    let r = read(fd, &buf, buf.count)
                    if r <= 0 { break }
                    data.append(contentsOf: buf[0..<r])
                }
                try? readH.close()
                if !expired.isSet { p.waitUntilExit() }
                wd.cancel()
                let out = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).last.map(String.init)
                cont.resume(returning: out?.hasPrefix("/") == true ? out : nil)
            }
        }
    }
}

@MainActor @Observable
public final class RestartController {
    public enum Phase: Equatable, Sendable {
        case idle
        case confirming
        case restarting
        case success
        case failure(String)
        case notFound
    }

    public static let copyCommand = "hermes gateway restart"
    public private(set) var phase: Phase = .idle
    private var phaseUntil: Date?
    /// Incremented every time a confirm is cancelled (Esc); the UI can use it for the cancel shake.
    public private(set) var cancelCount = 0
    private var lastAttempt: Date?
    /// True from just before `launcher.run` until it returns (can outlive `perform`).
    public private(set) var launchInFlight = false
    public private(set) var task: Task<Void, Never>?
    private var launchResult: LaunchResult?

    private let launcher: ProcessLauncher
    private let clock: @Sendable () -> Date
    private let sleep: @Sendable (TimeInterval) async -> Void
    private let readPID: @Sendable () -> Int32?
    private let isAlive: @Sendable (Int32) -> Bool
    private let resolveBinary: @Sendable () async -> String?
    private let resolveTimeout: TimeInterval
    private let resolveSleep: @Sendable (TimeInterval) async -> Void
    private let liveChatCount: @MainActor @Sendable () -> Int
    private let scheduler: @Sendable (TimeInterval) async -> Void
    /// Observable mirror of the 30 s cooldown so the UI re-renders when it ends.
    public private(set) var cooldownActive = false

    public static let confirmWindow: TimeInterval = 3
    public static let cooldown: TimeInterval = 30
    public static let pollLimit = 90

    public init(launcher: ProcessLauncher = SystemLauncher(),
                clock: @escaping @Sendable () -> Date = { Date() },
                sleep: @escaping @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) },
                readPID: @escaping @Sendable () -> Int32?,
                liveChatCount: @escaping @MainActor @Sendable () -> Int = { 0 },
                isAlive: @escaping @Sendable (Int32) -> Bool = { defaultIsAlive($0) },
                resolveBinary: @escaping @Sendable () async -> String?,
                scheduler: @escaping @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) },
                resolveTimeout: TimeInterval = 8,
                resolveSleep: @escaping @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }) {
        self.resolveTimeout = resolveTimeout; self.resolveSleep = resolveSleep; self.liveChatCount = liveChatCount
        self.scheduler = scheduler
        self.launcher = launcher; self.clock = clock; self.sleep = sleep; self.readPID = readPID
        self.isAlive = isAlive; self.resolveBinary = resolveBinary
    }

    public var inCooldown: Bool { lastAttempt.map { clock().timeIntervalSince($0) < Self.cooldown } ?? false }
    public var isBusy: Bool { phase == .restarting }
    /// The button is disabled while restarting or within the 30 s cooldown after an attempt.
    public var isDisabled: Bool { isBusy || launchInFlight || inCooldown }

    /// Re-evaluates timed state after `delay` (UI refresh); logic itself is clock-based and idempotent.
    private func scheduleTick(after delay: TimeInterval) {
        Task { [scheduler] in await scheduler(delay + 0.05); self.tick() }
    }

    /// Applies timed reverts (confirm window, success flash, failure display). Safe to call any time.
    public func tick() {
        if cooldownActive, !inCooldown { cooldownActive = false }
        guard let until = phaseUntil, clock() >= until else { return }
        if phase != .restarting { phase = .idle; phaseUntil = nil }
    }

    /// Returns true if the tap was accepted (arming or executing).
    @discardableResult
    public func tap() -> Bool {
        tick()
        guard !isDisabled else { return false }
        if phase == .confirming {
            phase = .restarting; phaseUntil = nil   // synchronously, so a second tap can never start another attempt
            task = Task { await self.perform() }
            return true
        }
        phase = .confirming
        phaseUntil = clock().addingTimeInterval(Self.confirmWindow)
        scheduleTick(after: Self.confirmWindow)
        return true
    }

    /// Resumes at most once: whichever of resolve / timeout finishes first wins.
    private final class Once: @unchecked Sendable {
        let lock = NSLock(); var done = false; let cont: CheckedContinuation<String?, Never>
        init(_ c: CheckedContinuation<String?, Never>) { cont = c }
        func resume(_ v: String?) { lock.lock(); let first = !done; done = true; lock.unlock(); if first { cont.resume(returning: v) } }
    }

    private func resolveWithTimeout() async -> String? {
        let resolve = resolveBinary, sleep = resolveSleep, limit = resolveTimeout
        return await withCheckedContinuation { (cont: CheckedContinuation<String?, Never>) in
            let once = Once(cont)
            Task.detached { once.resume(await resolve()) }
            Task.detached { await sleep(limit); once.resume(nil) }
        }
    }

    private func finishAttempt() {
        lastAttempt = clock(); cooldownActive = true
        scheduleTick(after: Self.cooldown)
    }

    func perform() async {
        phase = .restarting; phaseUntil = nil          // before resolving: blocks any further tap
        defer { finishAttempt() }
        guard let bin = await resolveWithTimeout() else {
            phase = .notFound; phaseUntil = clock().addingTimeInterval(10); scheduleTick(after: 10); return
        }
        launchResult = nil
        let old = readPID()
        let dir = (bin as NSString).deletingLastPathComponent
        let basePath = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
        // Confirm "y" only when it is the known interrupt-live-chats prompt; otherwise leave stdin empty.
        let stdin = liveChatCount() > 0 ? "y\n" : ""
        let spec = LaunchSpec(executable: bin, arguments: ["gateway", "restart"], stdin: stdin, path: dir + ":" + basePath, timeout: 120)
        let launcher = self.launcher
        launchInFlight = true
        Task {
            let r = await launcher.run(spec)
            self.launchResult = r
            self.launchInFlight = false
            self.finishAttempt()
        }
        for _ in 0..<Self.pollLimit {
            await sleep(1)
            if let new = readPID(), new != old, isAlive(new) {
                phase = .success; phaseUntil = clock().addingTimeInterval(4); scheduleTick(after: 4); return
            }
            if let r = launchResult, r.exitCode != 0 { return fail(r) }
        }
        fail(launchResult)
    }

    private func fail(_ r: LaunchResult?) {
        phase = .failure(Sanitizer.failureMessage(exitCode: r?.exitCode, timedOut: r?.timedOut ?? false))
        phaseUntil = clock().addingTimeInterval(Self.cooldown)
        scheduleTick(after: Self.cooldown)
    }

    /// Esc while confirming: back to idle. No-op in any other phase.
    public func cancelConfirm() {
        guard phase == .confirming else { return }
        phase = .idle; phaseUntil = nil; cancelCount += 1
    }

    public func dismissFailure() { if case .failure = phase { phase = .idle; phaseUntil = nil } }
}
