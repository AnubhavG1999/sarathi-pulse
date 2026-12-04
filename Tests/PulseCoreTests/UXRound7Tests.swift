import Testing
import Foundation
@testable import PulseCore

@Suite struct CollapseSetTests {
    @Test func toggleRoundTrips() {
        var c = CollapseSet()
        #expect(!c.isCollapsed("helpers"))
        c.toggle("helpers"); #expect(c.isCollapsed("helpers"))
        c.toggle("helpers"); #expect(!c.isCollapsed("helpers"))
        #expect(c.encoded.isEmpty)
    }
    @Test func unknownIDsDroppedAndEncodingStable() {
        var c = CollapseSet(["spend", "bogus", "helpers", "spend"])
        #expect(c.encoded == ["helpers", "spend"])
        c.toggle("nope")
        #expect(c.encoded == ["helpers", "spend"])
        c.toggle("health")
        #expect(c.encoded == ["health", "helpers", "spend"])
        #expect(CollapseSet(c.encoded) == c)
    }
    @Test func persistence() {
        let name = "pulse-test-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        CollapseSet(["health"]).save(to: d, persist: false)
        #expect(d.object(forKey: CollapseSet.defaultsKey) == nil)      // preview / persist:false never writes
        CollapseSet(["health", "spend"]).save(to: d, persist: true)
        #expect(d.stringArray(forKey: "collapsedSections") == ["health", "spend"])
        #expect(CollapseSet.load(from: d).isCollapsed("spend"))
        d.set(["junk", "helpers"], forKey: "collapsedSections")
        #expect(CollapseSet.load(from: d).encoded == ["helpers"])
    }
}

@Suite struct ToastAndDrawerTests {
    @Test func toastTiming() {
        var t = ToastTimer()
        #expect(!t.isVisible(at: 0))
        t.show(at: 0)
        #expect(t.isVisible(at: 1.19))
        #expect(!t.isVisible(at: 1.21))
        t.show(at: 0.8)
        #expect(t.isVisible(at: 1.9))
        #expect(!t.isVisible(at: 2.01))
    }
    @Test func drawerReducer() {
        var d = DrawerState()
        d.toggle("a"); #expect(d.open == "a")
        d.toggle("b"); #expect(d.open == "b")
        d.toggle("b"); #expect(d.open == nil)
        d.toggle("a"); d.toggle("a"); #expect(d.open == nil)
        d.toggle("a"); d.close(); #expect(d.open == nil)
    }
    @Test func sourceLabelCoversEveryKind() {
        for k in RightNowKind.allCases { #expect(!k.sourceLabel.isEmpty) }
        #expect(RightNowKind.pulse.sourceLabel == "Pulse note")
        #expect(RightNowKind.session.sourceLabel == "Live session")
        #expect(RightNowKind.build.sourceLabel == "Claude Code build")
        #expect(RightNowKind.cron.sourceLabel == "Scheduled job")
        #expect(RightNowKind.helpers.sourceLabel == "Helpers")
        #expect(RightNowKind.stalePulse.sourceLabel == "Pulse note (stale)")
    }
    @Test func startedFormat() {
        let cal = utcCal()
        #expect(Fmt.started(now0, now: now0, calendar: cal) == "14:13")
        #expect(Fmt.started(now0.addingTimeInterval(-86400), now: now0, calendar: cal) == "Sep 20 14:13")
    }
}

@Suite struct PreviewFlagTests {
    @Test func parsesAll() {
        let f = PreviewFlags.parse(["--force-hover", "rightNow", "--force-pressed", "restart", "--force-focus", "footer.logs",
                                    "--collapse", "helpers,bogus,spend", "--drawer", "helpers.row.0", "--toast", "--restart-phase", "confirming"])
        #expect(f.forceHover == "rightNow" && f.forcePressed == "restart" && f.forceFocus == "footer.logs")
        #expect(f.collapse == ["helpers", "spend"])
        #expect(f.drawer == "helpers.row.0" && f.toast && f.restartPhase == "confirming")
    }
    @Test func missingValues() {
        let f = PreviewFlags.parse(["--force-hover", "--collapse", "--restart-phase", "bogus", "--drawer"])
        #expect(f == PreviewFlags())
        #expect(PreviewFlags.parse([]) == PreviewFlags())
        #expect(PreviewFlags.parse(["--force-hover"]).forceHover == nil)
    }
}

@MainActor @Suite struct CancelConfirmTests {
    @Test func confirmingToIdle() {
        let w = FakeWorld(); let c = makeController(w)
        c.tap(); #expect(c.phase == .confirming)
        c.cancelConfirm()
        #expect(c.phase == .idle && c.cancelCount == 1)
    }
    @Test func noOpWhenIdle() {
        let w = FakeWorld(); let c = makeController(w)
        c.cancelConfirm()
        #expect(c.phase == .idle && c.cancelCount == 0)
    }
    @Test func noOpWhenRestarting() async {
        let w = FakeWorld(); w.pidAfterSleeps = (50, 200)
        let c = makeController(w)
        c.tap(); c.tap()
        #expect(c.phase == .restarting)
        c.cancelConfirm()
        #expect(c.phase == .restarting && c.cancelCount == 0)
        await c.task?.value
    }
}

// MARK: pulse_auto.json

@Suite struct AutoPulseTests {
    func auto(_ json: String, now: Date = now0) -> AutoPulse? {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let f = dir.appendingPathComponent("pulse_auto.json")
        write(json, to: f)
        return readAutoPulse(f, now: now)
    }
    func body(state: String = "tool", label: String = "Searching files", updated: Double = T0 - 20, extra: String = "") -> String {
        "{\"state\": \"\(state)\", \"label\": \"\(label)\", \"tool\": \"search_files\", \"since\": \(T0 - 120), \"updated_at\": \(updated), \"sessions\": 1\(extra)}"
    }

    @Test func freshAndStaleAndGarbled() {
        let fresh = auto(body())
        #expect(fresh?.fresh == true && fresh?.isActive == true && fresh?.label == "Searching files")
        #expect(fresh?.since == now0.addingTimeInterval(-120))
        let stale = auto(body(updated: T0 - 601))
        #expect(stale?.fresh == false && stale?.isActive == false)
        #expect(auto(body(updated: T0 - 599))?.fresh == true)
        #expect(auto("{not json") == nil)
        #expect(auto("[1,2]") == nil)
        #expect(auto("{\"state\": \"bogus\", \"updated_at\": \(T0)}") == nil)
        #expect(auto("{\"state\": \"tool\"}") == nil)
        #expect(readAutoPulse(URL(fileURLWithPath: "/nonexistent/pulse_auto.json"), now: now0) == nil)
    }
    @Test func labelsAreSanitized() {
        #expect(AutoPulseSanitizer.label("Searching files") == "Searching files")
        #expect(AutoPulseSanitizer.label("Tool: web-search") == "Tool: web-search")
        #expect(AutoPulseSanitizer.label("call +1 555 0100") == "Working")
        #expect(AutoPulseSanitizer.label("see /Users/me/secret.txt") == "Working")
        #expect(AutoPulseSanitizer.label(String(repeating: "a", count: 41)) == "Working")
        #expect(AutoPulseSanitizer.label(String(repeating: "a", count: 40)) == String(repeating: "a", count: 40))
        #expect(AutoPulseSanitizer.label("line one\nline two") == "Working")
        #expect(AutoPulseSanitizer.label("  ") == nil && AutoPulseSanitizer.label(nil) == nil)
        #expect(auto(body(label: "rm -rf /tmp"))?.label == "Working")
        #expect(auto(body(label: ""))?.label == "Working")
        #expect(auto(body(state: "thinking", label: ""))?.label == "Thinking")
    }
    @Test func sessionsClamped() {
        #expect(auto(body(extra: ""))?.extraSessions == 0)
        #expect(auto(body().replacingOccurrences(of: "\"sessions\": 1", with: "\"sessions\": 3"))?.extraSessions == 2)
        #expect(auto(body().replacingOccurrences(of: "\"sessions\": 1", with: "\"sessions\": -4"))?.sessions == 0)
        #expect(auto(body().replacingOccurrences(of: "\"sessions\": 1", with: "\"sessions\": 9999"))?.sessions == 99)
    }
}

@Suite struct AutoPulsePrecedenceTests {
    let h = StateDeriverTests()
    func a(_ kind: AutoPulse.Kind = .tool, fresh: Bool = true, sessions: Int = 1, label: String = "Searching files") -> AutoPulse {
        AutoPulse(kind: kind, label: label, tool: "search_files", since: now0.addingTimeInterval(-60), updatedAt: now0, sessions: sessions, fresh: fresh)
    }
    func derive(_ i: DeriverInputs) -> Derived { StateDeriver.derive(i, now: now0) }
    func inputs(auto: AutoPulse?, pulse: PulseNote? = nil, live: [LiveSession] = [], builds: [ClaudeBuild] = []) -> DeriverInputs {
        var i = h.inputs(db: h.db(live), pulse: pulse, builds: builds); i.auto = auto; return i
    }

    @Test func autoAloneShowsLabelAndState() {
        let d = derive(inputs(auto: a()))
        #expect(d.rightNow.kind == .auto && d.rightNow.title == "Searching files" && d.state == .working)
        #expect(d.rightNow.since == now0.addingTimeInterval(-60) && d.rightNow.activity == "search_files")
        let t = derive(inputs(auto: a(.thinking, label: "Thinking")))
        #expect(t.state == .thinking && t.rightNow.title == "Thinking…")
    }
    @Test func staleOrIdleAutoIsIgnored() {
        #expect(derive(inputs(auto: a(fresh: false))).rightNow.kind == .idle)
        #expect(derive(inputs(auto: a(.idle))).rightNow.kind == .idle)
        #expect(derive(inputs(auto: a(.idle))).state == .idle)
    }
    @Test func manualBeatsAutoAndAutoBecomesSecondary() {
        let d = derive(inputs(auto: a(sessions: 3), pulse: h.pulse()))
        #expect(d.rightNow.kind == .pulse && d.rightNow.title == "Doing X")
        #expect(d.rightNow.secondary == "Searching files" && d.rightNow.extraSessions == 2)
        let stalePulse = derive(inputs(auto: a(), pulse: h.pulse(fresh: false)))
        #expect(stalePulse.rightNow.kind == .auto)
    }
    @Test func autoBeatsLiveSessionAndBuild() {
        let live = [h.sess("a", .tool("terminal"))]
        let d = derive(inputs(auto: a(), live: live, builds: [h.build]))
        #expect(d.rightNow.kind == .auto)
        #expect(derive(inputs(auto: nil, live: live)).rightNow.kind == .session)
        #expect(derive(inputs(auto: nil, builds: [h.build])).rightNow.kind == .build)
    }
    @Test func loaderReadsFixtureAndDegrades() async {
        let loader = SnapshotLoader(paths: HermesPaths(root: Fx.root), ps: { nil }, cwd: { _ in nil })
        let snap = await loader.load(now: now0)
        #expect(snap.auto?.fresh == true && snap.auto?.sessions == 2)
        #expect(snap.derived.rightNow.kind == .pulse)                       // fresh manual note wins
        #expect(snap.derived.rightNow.secondary == "Searching files" && snap.derived.rightNow.extraSessions == 1)
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        write("garbage", to: dir.appendingPathComponent("notes/pulse_auto.json"))
        let snap2 = await SnapshotLoader(paths: HermesPaths(root: dir), ps: { nil }, cwd: { _ in nil }).load(now: now0)
        #expect(snap2.auto == nil)
    }
}
