import Testing
import Foundation
import SQLite3
@testable import PulseCore

struct SlowLauncher: ProcessLauncher {
    let world: FakeWorld
    func run(_ spec: LaunchSpec) async -> LaunchResult {
        world.record(spec)
        try? await Task.sleep(for: .milliseconds(300))
        return LaunchResult(exitCode: 0)
    }
}

@Suite struct SanitizerFixTests {
    @Test func labels() {   // item 1
        #expect(Sanitizer.safeLabel("texting Priya re dinner") == .tool("working"))
        #expect(Sanitizer.safeLabel("call 4155550134") == .tool("working"))
        #expect(Sanitizer.safeLabel("tool_x4155550134") == .tool("working"))
        #expect(Sanitizer.safeLabel("send_message:Priya") == .tool("send_message"))
        #expect(Sanitizer.safeLabel("whatsapp:Mom") == .tool("working"))
        #expect(Sanitizer.safeLabel("Terminal") == .tool("terminal"))
        #expect(Sanitizer.safeLabel("custom_tool") == .tool("working"))
        #expect(Sanitizer.safeLabel("web_search") == .tool("web_search"))
        #expect(Sanitizer.safeLabel("mcp.server:tool-1") == .tool("working"))
        #expect(Sanitizer.safeLabel("9lives") == .tool("working"))
        #expect(Sanitizer.safeLabel("a@b.com") == .tool("working"))
        #expect(Sanitizer.safeLabel("terminal") == .tool("terminal"))
    }
    @Test func source() {
        #expect(Sanitizer.safeSource("whatsapp") == "whatsapp")
        #expect(Sanitizer.safeSource("CLI") == "cli")
        #expect(Sanitizer.safeSource("Priya's phone") == "chat")
        #expect(Sanitizer.safeSource("telegram") == "chat")
    }
    @Test func processNames() {   // item 7
        #expect(Sanitizer.basename("API_KEY=sk-abc123 /usr/bin/python3 x.py") == "python3")
        #expect(Sanitizer.safeProcessName("A=1 B=2 rsync -a") == "rsync")
        #expect(Sanitizer.safeProcessName("API_KEY=sk-abc") == nil)
        let tmp = tempDir().appendingPathComponent("p.json")
        let json = #"[{"name":"texting Priya","status":"running"},{"command":"SECRET=sk-1 node app.js","status":"running"},"KEY=v rsync -a"]"#
        try? json.write(to: tmp, atomically: true, encoding: .utf8)
        let names = readProcesses(tmp, now: now0).value?.map(\.name) ?? []
        #expect(names == ["node", "rsync"])
    }
    @Test func failureLines() {   // item 8
        #expect(Sanitizer.failureMessage(exitCode: 3, timedOut: false) == "Restart failed (exit 3)")
        #expect(Sanitizer.failureMessage(exitCode: 0, timedOut: true) == "Timed out")
        #expect(Sanitizer.failureMessage(exitCode: 0, timedOut: false) == "Gateway did not come back")
        #expect(Sanitizer.failureMessage(exitCode: nil, timedOut: false) == "Gateway did not come back")
        #expect(Sanitizer.failureMessage(exitCode: 127, timedOut: false) == "hermes not found")
    }
}

@MainActor @Suite struct RestartFixTests {
    @Test func stdinOnlyWithLiveChats() async {   // item 9
        let w = FakeWorld(); w.pidAfterSleeps = (1, 200)
        let c = makeController(w, chats: 2)
        c.tap(); c.tap(); await c.task?.value
        #expect(w.specs[0].stdin == "y\n")
        let w2 = FakeWorld(); w2.pidAfterSleeps = (1, 200)
        let c2 = makeController(w2, chats: 0)
        c2.tap(); c2.tap(); await c2.task?.value
        #expect(w2.specs[0].stdin == "")
    }

    @Test func restartingBeforeResolveAndResolveTimeout() async {   // item 5
        let w = FakeWorld()
        let c = RestartController(launcher: FakeLauncher(world: w), clock: { w.now }, sleep: { await w.sleep($0) },
                                  readPID: { w.pid }, resolveBinary: { try? await Task.sleep(for: .seconds(3600)); return "/never" },
                                  scheduler: { _ in }, resolveTimeout: 0.05)
        c.tap(); c.tap()
        #expect(c.phase == .restarting)          // set before the binary is resolved
        #expect(!c.tap())                          // second tap rejected while resolving
        await c.task?.value
        #expect(c.phase == .notFound)              // hard timeout gave up
        #expect(w.specs.isEmpty)
    }

    @Test func launchInFlightBlocksAndCooldownFromEnd() async {   // item 3
        let w = FakeWorld()      // pid never changes -> poll limit while the slow launcher is still running
        let c = makeController(w, launcher: SlowLauncher(world: w))
        c.tap(); c.tap()
        await c.task?.value
        #expect(c.launchInFlight || c.isDisabled)
        try? await Task.sleep(for: .milliseconds(600))
        #expect(!c.launchInFlight)
        #expect(c.isDisabled)                      // cooldown restarted at attempt end
        w.advance(29); c.tick(); #expect(c.isDisabled)
        w.advance(2); c.tick(); #expect(!c.isDisabled)
    }

    @Test func launcherPolicy() {   // item 6
        let home = "/Users/me"
        #expect(LauncherPolicy.useRealLauncher(rootOverride: nil, env: [:], home: home, resolvedRoot: "/Users/me/.hermes"))
        #expect(!LauncherPolicy.useRealLauncher(rootOverride: "./fixtures/hermes", env: [:], home: home, resolvedRoot: "/Users/me/.hermes"))
        #expect(!LauncherPolicy.useRealLauncher(rootOverride: nil, env: ["HERMES_ROOT": "./fixtures/hermes"], home: home, resolvedRoot: "/x/fixtures/hermes"))
        #expect(!LauncherPolicy.useRealLauncher(rootOverride: nil, env: [:], home: home, resolvedRoot: "/Users/me/other"))
        let env = SystemLauncher.childEnvironment(base: ["HERMES_ROOT": "/x", "HOME": "/h", "PATH": "old"], path: "new")
        #expect(env["HERMES_ROOT"] == nil && env["PATH"] == "new" && env["HOME"] == "/h")
    }

    /// Items 2/4/5: real child processes (harmless /bin/sh scripts, never hermes).
    @Test func systemLauncherStderrCapAndKill() async {
        let dir = tempDir()
        let script = dir.appendingPathComponent("fake.sh")
        try? "#!/bin/sh\nhead -c 20000 /dev/zero | tr '\\0' 'x' >&2\necho out\nexit 3\n".write(to: script, atomically: true, encoding: .utf8)
        chmod(script.path, 0o755)
        let r = await SystemLauncher().run(LaunchSpec(executable: script.path, arguments: [], stdin: "", path: "/usr/bin:/bin", timeout: 10))
        #expect(r.exitCode == 3)
        #expect(r.stderr.utf8.count == 4096)
        let hang = dir.appendingPathComponent("hang.sh")
        try? "#!/bin/sh\ntrap '' TERM\nwhile true; do sleep 1; done\n".write(to: hang, atomically: true, encoding: .utf8)
        chmod(hang.path, 0o755)
        let start = Date()
        let h = await SystemLauncher().run(LaunchSpec(executable: hang.path, arguments: [], stdin: "", path: "/usr/bin:/bin", timeout: 0.5))
        #expect(h.timedOut)
        #expect(Date().timeIntervalSince(start) < 15)   // SIGTERM ignored -> SIGKILL after 5 s
    }

    @Test func writeToClosedPipeSurvivesWithSigpipeIgnored() {   // item 4 (handler installed in Entry.main)
        signal(SIGPIPE, SIG_IGN)
        let p = Pipe(); try? p.fileHandleForReading.close()
        #expect((try? p.fileHandleForWriting.write(contentsOf: Data("y\n".utf8))) == nil)
    }
}

@Suite struct ScannerAndStoreFixTests {
    let rows = [PSRow(pid: 10, elapsed: 5, command: "/usr/bin/python3 -m hermes_cli.main gateway run"),
                PSRow(pid: 11, elapsed: 5, command: "/usr/bin/vim notes.txt")]
    @Test func pidMustBeInRows() {   // item 10
        let dir = tempDir(); let pf = dir.appendingPathComponent("gateway.pid")
        try? "10".write(to: pf, atomically: true, encoding: .utf8)
        #expect(ProcessScanner.gateway(pidFile: pf, rows: rows, patterns: [], isAlive: { _ in true }) == .up(uptime: 5))
        try? "12".write(to: pf, atomically: true, encoding: .utf8)          // alive but not in ps
        #expect(ProcessScanner.gateway(pidFile: pf, rows: rows, patterns: [], isAlive: { _ in true }) == .down)
        try? "pid is 10 maybe".write(to: pf, atomically: true, encoding: .utf8)
        #expect(ProcessScanner.readPID(pf) == nil)                           // garbage: no digit fallback
    }

    static let realJSON = #"{"pid": 54958, "kind": "hermes-gateway", "argv": ["/path/main.py", "gateway", "run", "--external-supervisor"], "start_time": 179635590084, "hermes_home": "/x", "pidns": null}"#
    // The real gateway's ps command line is an inline python wrapper without "hermes"/"gateway".
    let wrapper = "python3 -I -c import os, sys; os.execv(sys.argv[1], sys.argv[1:])"

    @Test func realJSONPidFileIsUp() {
        let pf = tempDir().appendingPathComponent("gateway.pid"); write(Self.realJSON, to: pf)
        let rs = [PSRow(pid: 54958, elapsed: 3600, command: wrapper)]
        #expect(ProcessScanner.readPID(pf) == 54958)
        #expect(ProcessScanner.gateway(pidFile: pf, rows: rs, patterns: [], isAlive: { $0 == 54958 }) == .up(uptime: 3600))
        #expect(ProcessScanner.gateway(pidFile: pf, rows: rs, patterns: [], isAlive: { _ in false }) == .down)
    }
    @Test func plainIntegerPidFileIsUp() {
        let pf = tempDir().appendingPathComponent("gateway.pid"); write("54958\n", to: pf)
        let rs = [PSRow(pid: 54958, elapsed: 60, command: wrapper)]
        #expect(ProcessScanner.gateway(pidFile: pf, rows: rs, patterns: [], isAlive: { _ in true }) == .up(uptime: 60))
    }
    @Test func wrongKindIsDown() {
        let pf = tempDir().appendingPathComponent("gateway.pid"); write(#"{"pid": 54958, "kind": "other"}"#, to: pf)
        let rs = [PSRow(pid: 54958, elapsed: 60, command: wrapper)]
        #expect(ProcessScanner.readPID(pf) == nil)
        #expect(ProcessScanner.gateway(pidFile: pf, rows: rs, patterns: [], isAlive: { _ in true }) == .down)
    }
    @Test func stalePidFileIsDown() {
        let pf = tempDir().appendingPathComponent("gateway.pid"); write(Self.realJSON, to: pf)
        #expect(ProcessScanner.gateway(pidFile: pf, rows: [], patterns: [], isAlive: { _ in false }) == .down)   // dead pid
        #expect(ProcessScanner.gateway(pidFile: pf, rows: [], patterns: [], isAlive: { _ in true }) == .down)    // alive but unlisted
    }
    @Test func reusedPidIsDown() {
        let pf = tempDir().appendingPathComponent("gateway.pid"); write(Self.realJSON, to: pf)
        let mtime = FileStamp.of(pf)!.mtime
        let at = Date(timeIntervalSince1970: mtime + 1000)    // "now" is 1000 s after the pid file was written
        // started 500 s ago = 500 s after the file: reused. Started 900 s ago = 100 s after: within the 120 s slack.
        #expect(ProcessScanner.gateway(pidFile: pf, rows: [PSRow(pid: 54958, elapsed: 500, command: wrapper)], patterns: [], now: at, isAlive: { _ in true }) == .down)
        #expect(ProcessScanner.gateway(pidFile: pf, rows: [PSRow(pid: 54958, elapsed: 900, command: wrapper)], patterns: [], now: at, isAlive: { _ in true }) == .up(uptime: 900))
    }
    @Test func garbagePidFileIsDown() {
        let pf = tempDir().appendingPathComponent("gateway.pid")
        for g in ["", "not json", #"{"pid": "x"}"#, #"{"pid": -3}"#, "[1]"] {
            write(g, to: pf)
            #expect(ProcessScanner.readPID(pf) == nil)
            #expect(ProcessScanner.gateway(pidFile: pf, rows: rows, patterns: [], isAlive: { _ in true }) == .down)
        }
    }
    @Test func parsedPidValuesDifferAcrossRelaunch() {
        let a = tempDir().appendingPathComponent("a.pid"), b = tempDir().appendingPathComponent("b.pid")
        write(Self.realJSON, to: a); write(Self.realJSON.replacingOccurrences(of: "54958", with: "60001"), to: b)
        #expect(ProcessScanner.readPID(a) == 54958 && ProcessScanner.readPID(b) == 60001)
    }

    @Test func liveTrackerBehaviour() {
        var t = LiveTracker()
        let t0 = Date(timeIntervalSince1970: 1000)
        t.observe(live: ["a"], now: t0)                                   // seen mid-activity at launch
        #expect(t.liveSince("a") == nil && t.liveSince(["a"]) == nil)
        #expect(LiveTracker.elapsedText(since: t.liveSince("a"), now: t0) == nil)
        t.observe(live: ["a", "b"], now: t0 + 10)                         // b starts later
        #expect(t.liveSince("b") == t0 + 10)
        #expect(LiveTracker.elapsedText(since: t0 + 10, now: t0 + 45) == "35s")
        #expect(LiveTracker.elapsedText(since: t0 + 10, now: t0 + 10 + 125) == "2m 5s")
        t.observe(live: ["a"], now: t0 + 20)                              // b not live: grace starts
        t.observe(live: ["a", "b"], now: t0 + 100)                        // back within 90 s: same start
        #expect(t.liveSince("b") == t0 + 10)
        t.observe(live: ["a"], now: t0 + 110)
        t.observe(live: ["a"], now: t0 + 199)                             // 89 s not live: kept
        #expect(t.liveSince("b") == t0 + 10)
        t.observe(live: ["a"], now: t0 + 200)                             // 90 s: cleared
        #expect(t.liveSince("b") == nil)
        t.observe(live: ["a", "b"], now: t0 + 300)                        // new live period
        #expect(t.liveSince("b") == t0 + 300)
        #expect(t.liveSince(["a", "b"]) == nil)                           // any unknown start => unknown
    }
    @Test func sourceNames() {
        #expect(Sanitizer.sourceDisplayName("whatsapp") == "WhatsApp")
        #expect(Sanitizer.sourceDisplayName("WhatsApp") == "WhatsApp")
        #expect(Sanitizer.sourceDisplayName("cron") == "Cron")
        #expect(Sanitizer.sourceDisplayName("subagent") == "Helper")
        #expect(Sanitizer.sourceDisplayName("cli") == "CLI")
    }

    @Test func immutableWhenNoSidecars() {   // item 12
        let dir = tempDir(); let db = dir.appendingPathComponent("state.db")
        try? FileManager.default.copyItem(at: Fx.root.appendingPathComponent("state.db"), to: db)
        for ext in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: db.path + ext) }
        let store = SessionStore(url: db)
        #expect(store.read(now: now0).value != nil)
        #expect(!FileManager.default.fileExists(atPath: db.path + "-shm"))
        #expect(!FileManager.default.fileExists(atPath: db.path + "-wal"))
    }
}

@Suite struct ReviewRound3Tests {
    @Test func oneSidecarStillImmutable() {
        let dir = tempDir(); let db = dir.appendingPathComponent("state.db")
        try? FileManager.default.copyItem(at: Fx.root.appendingPathComponent("state.db"), to: db)
        for ext in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: db.path + ext) }
        FileManager.default.createFile(atPath: db.path + "-wal", contents: Data())
        let store = SessionStore(url: db)
        #expect(!store.hasSidecars)
        _ = store.read(now: now0)
        #expect(!FileManager.default.fileExists(atPath: db.path + "-shm"))
    }

    @Test func liveSessionSourceSanitised() {
        #expect(Sanitizer.safeSource("Priya Sharma") == "chat")
    }
}

@Suite struct IconPolicyTests {
    @Test func cadence() {   // round 8: continuous pulse at about 3 fps, no cap
        #expect(IconAnimatorPolicy.frames == 8)
        #expect(abs(IconAnimatorPolicy.interval - 1.0 / 6.0) < 0.01)
    }
}
