import Testing
import Foundation
@testable import PulseCore

@Suite struct KeyboardFocusTests {
    let order = ["a", "b", "c"]

    @Test func openShowsNoRing() {
        var m = KeyboardFocusModel()
        #expect(m.focusedID == nil)
        m.tab(order: order); m.reset()
        #expect(m.focusedID == nil)
    }
    @Test func tabFocusesFirstOnly() {
        var m = KeyboardFocusModel()
        m.tab(order: order)
        #expect(m.focusedID == "a")
        m.tab(order: order); #expect(m.focusedID == "b")
        m.tab(order: order, reverse: true); #expect(m.focusedID == "a")
        m.tab(order: order, reverse: true); #expect(m.focusedID == "c")   // wraps
    }
    @Test func arrowsMoveAndStopAtEnds() {
        var m = KeyboardFocusModel()
        m.arrow(order: order, forward: true); #expect(m.focusedID == "a")
        m.arrow(order: order, forward: true); #expect(m.focusedID == "b")
        m.arrow(order: order, forward: true); m.arrow(order: order, forward: true); #expect(m.focusedID == "c")
        m.arrow(order: order, forward: false); #expect(m.focusedID == "b")
    }
    @Test func mouseClearsRing() {
        var m = KeyboardFocusModel()
        m.tab(order: order); m.mouseActivity()
        #expect(m.focusedID == nil)
    }
    @Test func vanishedControlRestartsAtFirst() {
        var m = KeyboardFocusModel()
        m.tab(order: order); m.tab(order: ["x", "y"])
        #expect(m.focusedID == "x")
        m.tab(order: []); #expect(m.focusedID == nil)
    }
}

@Suite struct PanelTextTests {
    @Test func healthLines() {
        let ok = CronSummary(comingUp: [], runningNow: [], failed: [], recentFailures: [], everyCount: 3, everyFailed: 0)
        #expect(ok.healthLine == "3 background watchers · all OK")
        let bad = CronSummary(comingUp: [], runningNow: [], failed: [], recentFailures: [], everyCount: 3, everyFailed: 1)
        #expect(bad.healthLine == "3 background watchers · 1 failing")
        #expect(HealthText.locked(3) == "3 chats locked")
        #expect(HealthText.lockedTooltip == "Chats currently locked or blocked, as listed in notes/locked.json.")
        #expect(HealthText.watchersTooltip.hasPrefix("Short-interval background jobs (schedules starting with \"every\")."))
        #expect(!HealthText.memoryTooltip.contains("Sarathi") && HealthText.memoryTooltip.contains("memory plugin"))
    }
    @Test func spendLine() {
        #expect(spendLineText(today: "$1.95", input: "430k", output: "26k", cache: "925k") == "Today $1.95 · Fresh 430k · Out 26k · Cached 925k")
    }
}

@Suite struct HermesAppTests {
    let root = URL(fileURLWithPath: "/Users/x/.hermes")
    @Test func bundleLookupWins() {
        let u = URL(fileURLWithPath: "/Applications/Hermes.app")
        #expect(HermesApp.resolve(bundleLookup: { u }, root: root, home: "/Users/x", env: [:], isRealPackage: { _ in true }) == u)
    }
    @Test func fallsBackToSourceBuild() {
        let r = HermesApp.resolve(bundleLookup: { nil }, root: root, home: "/Users/x", env: [:], isRealPackage: { $0.path.hasSuffix("release/mac-arm64/Hermes.app") })
        #expect(r?.path == "/Users/x/.hermes/hermes-agent/apps/desktop/release/mac-arm64/Hermes.app")
    }
    @Test func notFound() {
        #expect(HermesApp.resolve(bundleLookup: { nil }, root: root, home: "/Users/x", env: [:], isRealPackage: { _ in false }) == nil)
        #expect(HermesApp.notFoundMessage == "Hermes desktop app not found")
    }
}

@Suite struct LibprocTests {
    @Test func listsThisProcess() {
        let me = getpid()
        let rows = ProcessScanner.listProcesses()
        let mine = rows.first { $0.pid == me }
        #expect(mine != nil)
        #expect(rows.count > 10)
        #expect((mine?.elapsed ?? -1) >= 0 && (mine?.elapsed ?? 1e9) < 86400)
        #expect(!(mine?.command.isEmpty ?? true))
    }
    @Test func textRoundTripsThroughParsePS() async {
        let text = await ProcessScanner.runPS() ?? ""
        let rows = ProcessScanner.parsePS(text)
        #expect(rows.count > 10)
        #expect(rows.contains { $0.pid == getpid() })
    }
    @Test func etimeFormat() {
        #expect(ProcessScanner.formatETime(59) == "00:59")
        #expect(ProcessScanner.formatETime(3725) == "01:02:05")
        #expect(ProcessScanner.formatETime(90061) == "1-01:01:01")
        for s in [0.0, 59, 3725, 90061, 500000] { #expect(ProcessScanner.parseETime(ProcessScanner.formatETime(s)) == s) }
    }
    @Test func procArgs() {
        var b: [UInt8] = [2, 0, 0, 0]
        b += Array("/usr/local/bin/claude".utf8) + [0, 0, 0]
        b += Array("claude".utf8) + [0] + Array("--flag x".utf8) + [0] + Array("ENV=1".utf8) + [0]
        #expect(ProcessScanner.parseProcArgs(b) == "claude --flag x")
        #expect(ProcessScanner.parseProcArgs([1, 0]) == nil)
    }
}

@Suite struct ShellWrapperTests {
    @Test func shellWrapperIgnored() {
        let rows = ProcessScanner.parsePS("""
        100 09:15 bash -c cd /Users/x/pulse-hook; claude -p build
        101 09:15 claude -p build
        102 00:30 /bin/zsh
        """)
        let b = ProcessScanner.builds(from: rows, selfPID: 1, home: "/Users/x", cwd: { _ in "/Users/x/pulse-hook" })
        #expect(b.count == 1 && b[0].label == "pulse-hook" && b[0].id == 101)
        let lone = ProcessScanner.builds(from: ProcessScanner.parsePS("102 00:30 /bin/zsh\n103 00:30 cd /tmp"), selfPID: 1, home: "/Users/x", cwd: { _ in nil })
        #expect(lone.isEmpty)
        #expect(Sanitizer.isShellWrapper("bash -c cd /x; claude") && Sanitizer.isShellWrapper("cd /x") && !Sanitizer.isShellWrapper("claude -p hi"))
    }
    /// 1.2.1: running shell wrappers are no longer dropped (they count as Working); they are named "script".
    /// Wrappers that are not running are still left out of the list.
    @Test func processFileNamesWrappersScript() throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("procs-\(UUID().uuidString).json")
        try Data(#"[{"command":"bash -c cd /x; claude","status":"running"},{"command":"cd /x","status":"running"},{"command":"claude -p hi","status":"running"},{"command":"bash queued.sh","status":"queued"},"sh -c idle"]"#.utf8).write(to: u)
        defer { try? FileManager.default.removeItem(at: u) }
        let r = readProcesses(u, now: Date()).value ?? []
        #expect(r.map(\.name) == ["script", "script", "claude"])
    }
    @Test func wrapperVariants() {
        for c in ["/bin/bash -lc cd /x; claude -p hi", "zsh -ic cd /x", "(cd /x; bash -c foo)", "cd", "cd /x && sh"] { #expect(Sanitizer.isShellWrapper(c), "\(c)") }
        #expect(!Sanitizer.isShellWrapper("/usr/local/bin/claude -p hi") && !Sanitizer.isShellWrapper("codex exec --foo"))
    }
    @Test func labels() {
        #expect(HealthText.memory(recalls: 36, blocked: 0) == "Memory recalls 36 · Blocked 0 today")
        #expect(HealthText.spendTooltip.hasPrefix("Fresh = new input tokens"))
    }
}
