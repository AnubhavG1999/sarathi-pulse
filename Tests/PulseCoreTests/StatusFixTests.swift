import Testing
import Foundation
import SQLite3
@testable import PulseCore

// 1.2.1 status fixes. Test ids (A1, B1, F1, R3, ...) follow REVIEW.md sections 4 and 5.

private func file(_ name: String, _ json: String) -> URL {
    let u = tempDir().appendingPathComponent(name)
    write(json, to: u)
    return u
}

private func note(_ json: String, now: Date = now0) -> PulseNote? { readPulseNote(file("pulse.json", json), now: now) }
private func auto(_ json: String, now: Date = now0) -> AutoPulse? { readAutoPulse(file("pulse_auto.json", json), now: now) }

private let quietCron = CronSummary(comingUp: [], runningNow: [], failed: [], recentFailures: [], everyCount: 0, everyFailed: 0)

private func derive(pulse: PulseNote? = nil, auto: AutoPulse? = nil, procs: [BGProcess] = [], live: [LiveSession] = []) -> Derived {
    let db = DBData(live: live, spendRows: [], latestModel: nil, lastActivity: nil, degraded: false)
    let i = DeriverInputs(hermesFound: true, db: .ok(db), cron: .ok(quietCron), processes: .ok(procs), pulse: pulse,
                          builds: [], gateway: .up(uptime: 1000), auto: auto)
    return StateDeriver.derive(i, now: now0)
}

private func procs(_ json: String, alive: @escaping (Int32) -> Bool = { _ in true },
                   start: @escaping (Int32) -> Date? = { _ in nil }) -> [BGProcess] {
    readProcesses(file("processes.json", json), now: now0, isAlive: alive, startTime: start).value ?? []
}

// MARK: P0: empty `now`

@Suite struct EmptyPulseNoteTests {
    @Test func a1EmptyNowIsIgnored() {
        #expect(note(#"{"now":"","detail":"","started_at":0,"updated_at":\#(T0)}"#) == nil)
        let d = derive(pulse: nil)
        #expect(d.state == .idle && d.rightNow.kind == .idle)
    }
    @Test func a2WhitespaceNowIsIgnored() {
        #expect(note(#"{"now":"   ","updated_at":\#(T0)}"#) == nil)
        #expect(note(#"{"now":"\t \n  ","updated_at":\#(T0)}"#) == nil)
        #expect(note(#"{"now":"\n\nBuilding","updated_at":\#(T0)}"#)?.now == "Building")
    }
    @Test func a3EmptyDetailNeverReadsLastUpdateBlank() throws {
        let n = try #require(note(#"{"now":"Building","detail":"","updated_at":\#(T0 - 1000)}"#))
        #expect(n.detail == nil && !n.fresh)
        let d = derive(pulse: n)
        #expect(d.state == .idle)
        #expect(d.rightNow.kind == .stalePulse && d.rightNow.dimmed)
        #expect(d.rightNow.detail == "Last update Building")
        #expect(note(#"{"now":"Building","detail":"   ","updated_at":\#(T0 - 1000)}"#)?.detail == nil)
        #expect(note(#"{"now":"Building","detail":"step two","updated_at":\#(T0 - 1000)}"#)?.detail == "step two")
    }
    @Test func a4ValidNoteStillWorks() throws {
        let n = try #require(note(#"{"now":"Building","updated_at":\#(T0)}"#))
        let d = derive(pulse: n)
        #expect(d.state == .working && d.rightNow.title == "Building" && d.rightNow.kind == .pulse)
    }
}

// MARK: P1: processes.json drives Working

@Suite struct ProcessRegistryTests {
    @Test func b1ShellWrapperCountsAsScript() {
        let r = procs(#"[{"command":"bash build.sh","pid":4242,"started_at":\#(T0)}]"#, start: { _ in now0 })
        #expect(r.map(\.name) == ["script"] && r.allSatisfy(\.isRunning))
        #expect(derive(procs: r).state == .working)
        #expect(BGProcess.displayed(r).map(\.name) == ["script"])
        for c in ["sh -c 'make all'", "cd ~/proj && bash run.sh", "/bin/zsh -lc ./go"] {
            let one = procs(#"[{"command":"\#(c)","pid":4242}]"#)
            #expect(one.map(\.name) == ["script"] && one.allSatisfy(\.isRunning), "\(c)")
        }
        // A dead wrapper is not listed at all.
        #expect(procs(#"[{"command":"bash build.sh","pid":4242}]"#, alive: { _ in false }).isEmpty)
    }
    @Test func b2ExitMarkersAreTerminal() {
        #expect(procs(#"[{"command":"python3 x.py","pid":4242,"exited":true}]"#).isEmpty)
        #expect(procs(#"[{"command":"python3 x.py","pid":4242,"exit_code":0}]"#).isEmpty)
        #expect(procs(#"[{"command":"python3 x.py","pid":4242,"exit_code":1,"status":"running"}]"#).isEmpty)
        #expect(procs(#"[{"command":"python3 x.py","pid":4242,"finished_at":\#(T0 - 5)}]"#).isEmpty)
        // Absent or null markers do not end a job.
        let live = procs(#"[{"command":"python3 x.py","pid":4242,"exited":false,"exit_code":null,"finished_at":null}]"#)
        #expect(live.map(\.name) == ["python3"] && live.allSatisfy(\.isRunning))
    }
    @Test func b3ReusedPidIsNotRunning() {
        func running(_ json: String, _ start: Date?) -> [Bool] { procs(json, start: { _ in start }).map(\.isRunning) }
        let json = #"[{"command":"python3 x.py","pid":4242,"started_at":\#(T0 - 3600)}]"#
        #expect(running(json, now0.addingTimeInterval(-3600 + 6)) == [])
        #expect(running(json, now0) == [])   // R10: a 1 hour difference
        #expect(running(json, now0.addingTimeInterval(-3600 + 4)) == [true])
        // Start time unreadable, or no started_at: liveness alone decides, as before.
        #expect(running(json, nil) == [true])
        #expect(running(#"[{"command":"python3 x.py","pid":4242}]"#, now0) == [true])
        // An explicit status is trusted; the guard only applies when liveness comes from the pid.
        #expect(running(#"[{"command":"python3 x.py","pid":4242,"status":"running","started_at":\#(T0 - 3600)}]"#, now0) == [true])
    }
    @Test func b3EpermIsNotAliveForJobs() {
        #expect(jobIsAlive(getpid()))
        #expect(registryPIDRunning(getpid(), started: nil, isAlive: jobIsAlive, startTime: ProcessScanner.startTime))
        if getuid() != 0 {   // pid 1 (launchd) belongs to root: kill(1, 0) fails with EPERM for a normal user
            #expect(!jobIsAlive(1))
            #expect(defaultIsAlive(1))   // the gateway check keeps its rule
        }
    }
    @Test func libprocStartTimeMatchesThisProcess() throws {
        let st = try #require(ProcessScanner.startTime(getpid()))
        let row = try #require(ProcessScanner.listProcesses().first { $0.pid == getpid() })
        #expect(abs(Date().addingTimeInterval(-row.elapsed).timeIntervalSince(st)) < 3)
        #expect(ProcessScanner.startTime(-1) == nil)
    }
    @Test func b4CapAppliesAfterFiltering() {
        let queued = (1...5).map { #"{"command":"job\#($0)","status":"queued"}"# }.joined(separator: ",")
        let r = procs("[\(queued),{\"command\":\"rsync -a\",\"status\":\"running\"}]")
        #expect(r.count == 6)
        #expect(derive(procs: r).state == .working)
        let shown = BGProcess.displayed(r)
        #expect(shown.count == 5 && shown.contains { $0.name == "rsync" })
        #expect(shown.map(\.name) == ["job1", "job2", "job3", "job4", "rsync"])   // original order kept
        // Terminal entries never take a place.
        let done = (1...5).map { #"{"command":"old\#($0)","pid":4242,"exited":true}"# }.joined(separator: ",")
        #expect(procs("[\(done),{\"command\":\"rsync -a\",\"status\":\"running\"}]").map(\.name) == ["rsync"])
        let few = procs(#"[{"command":"a","status":"queued"},{"command":"b","status":"running"}]"#)
        #expect(BGProcess.displayed(few) == few)
    }
    @Test func loaderUsesJobLivenessAndStartTime() async {
        let root = tempDir()
        write("1", to: root.appendingPathComponent("gateway.pid"))
        write(#"[{"command":"bash build.sh","pid":4242,"started_at":\#(T0 - 30)}]"#, to: root.appendingPathComponent("processes.json"))
        func load(start: Date?) async -> Snapshot {
            let l = SnapshotLoader(paths: HermesPaths(root: root), calendar: utcCal(), ps: { "    1 01:00:00 hermes gateway\n" },
                                   cwd: { _ in nil }, isAlive: { $0 == 1 }, selfPID: 99, home: "/Users/x",
                                   jobAlive: { $0 == 4242 }, startTime: { _ in start })
            return await l.load(now: now0)
        }
        let ok = await load(start: now0.addingTimeInterval(-30))
        #expect(ok.processes.value?.map(\.name) == ["script"] && ok.derived.state == .working)
        let reused = await load(start: now0.addingTimeInterval(-10))
        #expect(reused.processes.value?.isEmpty == true && reused.derived.state == .idle)
    }
}

// MARK: P1: future timestamps

@Suite struct FutureTimestampTests {
    @Test func f1PulseNote() {
        #expect(note(#"{"now":"Building","updated_at":\#(T0 + 300)}"#) == nil)
        #expect(note(#"{"now":"Building","updated_at":\#(T0 + 86400)}"#) == nil)   // R1
        #expect(note(#"{"now":"Building","updated_at":\#(T0 + 121)}"#) == nil)
        #expect(note(#"{"now":"Building","updated_at":\#(T0 + 120)}"#)?.fresh == true)
        #expect(note(#"{"now":"Building","updated_at":\#(T0 + 60)}"#)?.fresh == true)
    }
    @Test func f2AutoPulse() {
        func body(_ u: Double) -> String { #"{"state":"tool","label":"Searching files","updated_at":\#(u),"sessions":1}"# }
        #expect(auto(body(T0 + 300)) == nil)
        #expect(auto(body(T0 + 86400)) == nil)
        #expect(auto(body(T0 + 121)) == nil)
        #expect(auto(body(T0 + 120))?.isActive == true)
        #expect(auto(body(T0 + 60))?.isActive == true)
        #expect(derive(auto: auto(body(T0 + 300))).state == .idle)
    }
    @Test func f3FutureSessionIsNotLive() {
        func s(_ offset: TimeInterval) -> LiveSession {
            LiveSession(id: "s", source: "cli", startedAt: now0.addingTimeInterval(-600), lastActivity: now0.addingTimeInterval(offset),
                        activity: .thinking, isSubagent: false, model: nil)
        }
        #expect(derive(live: [s(300)]).state == .idle)
        #expect(derive(live: [s(3600)]).state == .idle)   // R2
        #expect(derive(live: [s(60)]).state == .thinking)
        #expect(derive(live: [s(-90)]).state == .thinking)
        #expect(derive(live: [s(-91)]).state == .idle)
        #expect(isLiveActivity(now0.addingTimeInterval(120), now: now0) && !isLiveActivity(now0.addingTimeInterval(121), now: now0))
    }
    @Test func f3SessionStoreDropsFutureRows() {
        let dir = tempDir(); let path = dir.appendingPathComponent("state.db")
        let db = openWriter(path)
        execSQL(db, """
        CREATE TABLE sessions (id TEXT, source TEXT, started_at REAL, last_activity_at REAL, last_activity_description TEXT, ended_at REAL);
        INSERT INTO sessions VALUES ('future', 'cli', \(T0 - 600), \(T0 + 300), 'terminal', NULL);
        INSERT INTO sessions VALUES ('now', 'cli', \(T0 - 600), \(T0 - 10), 'terminal', NULL);
        INSERT INTO sessions VALUES ('soon', 'cli', \(T0 - 600), \(T0 + 60), 'terminal', NULL);
        """)
        sqlite3_close(db)
        let live = SessionStore(url: path).read(now: now0).value?.live.map(\.id) ?? []
        #expect(Set(live) == ["now", "soon"])
    }
}

// MARK: boundaries (REVIEW.md section 4)

@Suite struct StatusBoundaryTests {
    @Test func r3AutoToolExpiresAfterTenMinutes() {
        func body(_ u: Double) -> String { #"{"state":"tool","label":"Running a command","updated_at":\#(u),"sessions":1}"# }
        #expect(derive(auto: auto(body(T0 - 599))).state == .working)
        #expect(derive(auto: auto(body(T0 - 601))).state == .idle)
        // sessions: 0 with state tool (busy with no live turn) is still Working, with no "+N more".
        let zero = auto(#"{"state":"tool","label":"Waiting on a background job","updated_at":\#(T0 - 5),"sessions":0}"#)
        #expect(zero?.extraSessions == 0 && derive(auto: zero).state == .working)
    }
    @Test func r8ManualNoteFreshStaleGone() throws {
        func n(_ age: Double) -> PulseNote? { note(#"{"now":"Building X","updated_at":\#(T0 - age)}"#) }
        let fresh = try #require(n(899))
        #expect(derive(pulse: fresh).state == .working)
        let staleNote = try #require(n(901))
        let stale = derive(pulse: staleNote)
        #expect(stale.state == .idle && stale.rightNow.kind == .stalePulse && stale.rightNow.dimmed)
        #expect(stale.rightNow.detail == "Last update Building X")
        #expect(n(7199) != nil)
        #expect(n(7201) == nil)
        #expect(derive(pulse: n(7201)).rightNow.kind == .idle)
    }
}
