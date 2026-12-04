import Testing
import Foundation
@testable import PulseCore

@Suite struct ProcessScannerTests {
    var rows: [PSRow] { ProcessScanner.parsePS((try? String(contentsOf: Fx.variant("ps_output.txt"), encoding: .utf8)) ?? "") }

    @Test func etimeForms() {
        #expect(ProcessScanner.parseETime("05:02") == 302)
        #expect(ProcessScanner.parseETime("01:02:03") == 3723)
        #expect(ProcessScanner.parseETime("3-04:05:06") == 273906)
        #expect(ProcessScanner.parseETime("garbage") == nil)
    }
    @Test func parseAndExclusions() {
        #expect(rows.count == 7)
        let builds = ProcessScanner.builds(from: rows, selfPID: 4105, home: "/Users/x", cwd: { _ in nil })
        // claude binary + node @anthropic-ai/claude-code; not Claude.app helper, not ourselves, not ps
        #expect(Set(builds.map(\.id)) == [4101, 4102])
        #expect(builds[0].id == 4102)  // longest-running first
        #expect(builds.allSatisfy { $0.label == "Claude Code build" })
    }
    @Test func gatewayViaPidFile() {
        let dir = tempDir(); let pf = dir.appendingPathComponent("gateway.pid")
        write("4104\n", to: pf)
        #expect(ProcessScanner.gateway(pidFile: pf, rows: rows, patterns: [], isAlive: { $0 == 4104 }) == .up(uptime: 273906))
        #expect(ProcessScanner.gateway(pidFile: pf, rows: rows, patterns: [], isAlive: { _ in false }) == .down)
        #expect(ProcessScanner.gateway(pidFile: dir.appendingPathComponent("none"), rows: rows, patterns: [], isAlive: { _ in true }) == .down)
        write(#"{"pid": 4104, "kind": "hermes-gateway"}"#, to: pf)
        #expect(ProcessScanner.readPID(pf) == 4104)
    }
    @Test func gatewayPatternFallback() {
        let missing = tempDir().appendingPathComponent("none")
        #expect(ProcessScanner.gateway(pidFile: missing, rows: rows, patterns: ["HERMES", "gateway"]) != .down)
        #expect(ProcessScanner.gateway(pidFile: missing, rows: rows, patterns: ["nomatch"]) == .down)
    }
    @Test func buildLabels() {
        let home = "/Users/me"
        #expect(ProcessScanner.deriveBuildLabel(cwd: "/Users/me", home: home) == "home")
        #expect(ProcessScanner.deriveBuildLabel(cwd: "/Users/me/proj/menubar", home: home) == "menubar")
        #expect(ProcessScanner.deriveBuildLabel(cwd: "/Users/me/proj/src", home: home) == "proj/src")
        #expect(ProcessScanner.deriveBuildLabel(cwd: "/Users/me/proj/3f2a9c1e-77ab", home: home) == "proj/3f2a9c1e-77ab")
        #expect(ProcessScanner.deriveBuildLabel(cwd: "/a/" + String(repeating: "n", count: 40), home: home).count == 28)
    }
    @Test func cwdOfSelf() {
        #expect(ProcessScanner.cwd(getpid()) != nil)
    }
}

@Suite struct StateDeriverTests {
    func pulse(fresh: Bool = true, step: (Int, Int)? = nil) -> PulseNote {
        PulseNote(now: "Doing X", detail: "d", startedAt: now0.addingTimeInterval(-100), step: step, eta: "5m", updatedAt: now0, fresh: fresh)
    }
    func sess(_ id: String, sub: Bool = false, _ a: ActivityLabel, age: TimeInterval = 10) -> LiveSession {
        LiveSession(id: id, source: sub ? "subagent" : "whatsapp", startedAt: now0.addingTimeInterval(-300), lastActivity: now0.addingTimeInterval(-age), activity: a, isSubagent: sub, model: nil)
    }
    func db(_ live: [LiveSession] = []) -> Source<DBData> { .ok(DBData(live: live, spendRows: [], latestModel: "m", lastActivity: now0.addingTimeInterval(-3 * 3600 - 300), degraded: false)) }
    func cron(running: Bool = false, recent: Bool = false) -> Source<CronSummary> {
        let j = CronJob(name: "job", schedule: "0 1 * * *", enabled: true, state: "scheduled", nextRun: nil, lastRun: now0, lastStatus: "error")
        return .ok(CronSummary(comingUp: [], runningNow: running ? [j] : [], failed: recent ? [j] : [], recentFailures: recent ? [j] : [], everyCount: 0, everyFailed: 0))
    }
    func inputs(db: Source<DBData>? = nil, cron c: Source<CronSummary>? = nil, procs: [BGProcess] = [], pulse: PulseNote? = nil, builds: [ClaudeBuild] = [],
                gw: GatewayStatus = .up(uptime: 5), streak: Int = 0) -> DeriverInputs {
        DeriverInputs(hermesFound: true, db: db ?? self.db(), cron: c ?? cron(), processes: .ok(procs), pulse: pulse, builds: builds, gateway: gw, dbErrorStreak: streak)
    }
    let build = ClaudeBuild(id: 1, elapsed: 120, label: "proj")

    @Test func statePrecedence() {
        func st(_ i: DeriverInputs) -> PulseState { StateDeriver.derive(i, now: now0).state }
        #expect(st(inputs()) == .idle)
        #expect(st(inputs(db: db([sess("a", .thinking)]))) == .thinking)
        #expect(st(inputs(db: db([sess("a", .tool("web_search"))]))) == .working)
        #expect(st(inputs(db: db([sess("s", sub: true, .tool("x"))]))) == .working)
        #expect(st(inputs(cron: cron(running: true))) == .working)
        #expect(st(inputs(procs: [BGProcess(name: "p", elapsed: 1, status: "running")])) == .working)
        #expect(st(inputs(procs: [BGProcess(name: "p", elapsed: 1, status: nil)])) == .idle)
        #expect(st(inputs(pulse: pulse())) == .working)
        #expect(st(inputs(pulse: pulse(fresh: false))) == .idle)
        #expect(st(inputs(db: db([sess("a", .thinking)]), builds: [build])) == .building)
        #expect(st(inputs(pulse: pulse(), builds: [build])) == .building)
        #expect(st(inputs(builds: [build], gw: .down)) == .problem)
        #expect(st(inputs(cron: cron(recent: true))) == .problem)
        #expect(st(inputs(gw: .down)) == .problem)
        #expect(st(inputs(db: .error("x"), streak: 2)) == .idle)
        #expect(st(inputs(db: .error("x"), streak: 3)) == .problem)
        #expect(st(inputs(gw: .unknown)) == .idle)
    }
    @Test func staleSessionIsNotLive() {
        #expect(StateDeriver.derive(inputs(db: db([sess("a", .tool("x"), age: 95)])), now: now0).state == .idle)
    }
    @Test func notFound() {
        var i = inputs(); i.hermesFound = false
        let d = StateDeriver.derive(i, now: now0)
        #expect(d.state == .idle)
        #expect(d.subtitle == "Hermes not found at ~/.hermes")
    }
    @Test func rightNowFallbacks() {
        func rn(_ i: DeriverInputs) -> RightNow { StateDeriver.derive(i, now: now0).rightNow }
        let p = rn(inputs(db: db([sess("a", .tool("x"))]), pulse: pulse(step: (3, 7))))
        #expect(p.kind == .pulse && p.title == "Doing X" && p.detail == "d" && p.eta == "5m")
        #expect(abs((p.progress ?? 0) - 3.0 / 7.0) < 1e-9 && p.stepText == "Step 3 of 7")
        let s = rn(inputs(db: db([sess("a", .tool("web_search"))])))
        #expect(s.kind == .session && s.title == "Using web_search" && s.detail == "WhatsApp session")
        #expect(rn(inputs(db: db([sess("a", .thinking)]))).title == "Thinking…")
        let b = rn(inputs(builds: [build]))
        #expect(b.kind == .build && b.title == "Building proj" && b.detail == "Claude Code")
        let c = rn(inputs(cron: cron(running: true)))
        #expect(c.kind == .cron && c.title == "Running job" && c.detail == "Scheduled job")
        let h = rn(inputs(db: db([sess("s1", sub: true, .tool("x")), sess("s2", sub: true, .tool("y"))])))
        #expect(h.kind == .helpers && h.title == "2 helpers working")
        #expect(rn(inputs(db: db([sess("s1", sub: true, .tool("x"))]))).title == "1 helper working")
        let stale = rn(inputs(pulse: pulse(fresh: false)))
        #expect(stale.kind == .stalePulse && stale.dimmed && stale.detail == "Last update d")
        let idle = rn(inputs())
        #expect(idle.kind == .idle && idle.title == "Nothing running. Quiet." && idle.detail == "Last active 3h 5m ago")
    }
    @Test func hysteresis() {
        var h = Hysteresis()
        #expect(h.apply(.working, now: now0) == .working)                                     // upgrade immediate
        #expect(h.apply(.idle, now: now0.addingTimeInterval(1)) == .working)                  // 1st lower poll
        #expect(h.apply(.idle, now: now0.addingTimeInterval(3)) == .working)                  // 2nd poll but < 6 s
        #expect(h.apply(.idle, now: now0.addingTimeInterval(8)) == .idle)                     // >= 6 s since first
        #expect(h.apply(.working, now: now0.addingTimeInterval(9)) == .working)
        #expect(h.apply(.idle, now: now0.addingTimeInterval(10)) == .working)
        #expect(h.apply(.working, now: now0.addingTimeInterval(11)) == .working)              // pending cancelled
        #expect(h.apply(.problem, now: now0.addingTimeInterval(12)) == .problem)              // immediate
    }
}

@Suite struct LoaderIntegrationTests {
    func loader(root: URL, ps: String? = nil) -> SnapshotLoader {
        SnapshotLoader(paths: HermesPaths(root: root), calendar: utcCal(),
                       ps: { ps ?? "    1 5-01:02:03 /usr/bin/python3 -m hermes_cli.main gateway run\n 4101 05:02 /usr/local/bin/claude\n" }, cwd: { _ in nil },
                       isAlive: { $0 == 1 }, selfPID: 99, home: "/Users/x")
    }

    @Test func fullTree() async throws {
        // Copy the fixture so the SQLite -shm/-wal side files never land in the repo.
        let tmp = tempDir().appendingPathComponent("hermes")
        try FileManager.default.copyItem(at: Fx.root, to: tmp)
        let snap = await loader(root: tmp).load(now: now0)
        #expect(snap.hermesFound)
        let db = try #require(snap.db.value)
        #expect(db.live.count == 4)
        #expect(snap.liveChatCount == 2)
        #expect(abs(snap.spend.today - 1.95) < 1e-9)
        #expect(snap.cron.value?.runningNow.map(\.name) == ["just-ran"])
        #expect(snap.processes.value?.map(\.name) == ["python3", "rsync"])
        #expect(snap.pulse?.fresh == true)
        #expect(snap.builds.map(\.id) == [4101])
        #expect(snap.gateway == .up(uptime: 435723))
        #expect(snap.graph.value == GraphCounts(recalls: 4, denials: 1))
        #expect(snap.lockedCount == 3)
        #expect(snap.derived.state == .problem)  // recent cron failures in the fixture
        #expect(snap.model == "claude-sonnet-5-5")
    }

    @Test func nonexistentRoot() async {
        let snap = await loader(root: tempDir().appendingPathComponent("nope")).load(now: now0)
        #expect(!snap.hermesFound)
        for case .noData in [snap.db.isError ? Source<Int>.error("") : .noData] {}
        if case .noData = snap.db {} else { Issue.record("db") }
        if case .noData = snap.cron {} else { Issue.record("cron") }
        if case .noData = snap.processes {} else { Issue.record("processes") }
        if case .noData = snap.graph {} else { Issue.record("graph") }
        #expect(snap.pulse == nil && snap.lockedCount == nil && snap.builds.isEmpty)
        #expect(snap.derived.state == .idle)
        #expect(snap.derived.subtitle != nil)
    }

    @Test func emptyRootDegradesGracefully() async {
        let root = tempDir()
        let snap = await loader(root: root).load(now: now0)
        #expect(snap.hermesFound)
        if case .noData = snap.db {} else { Issue.record("db") }
        #expect(snap.gateway == .down)  // no gateway.pid
        #expect(snap.derived.state == .problem)
    }
}
