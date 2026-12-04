import Testing
import Foundation
@testable import PulseCore

/// Shared fake time + state for the restart tests. `sleep` advances the clock instantly.
final class FakeWorld: @unchecked Sendable {
    private let lock = NSLock()
    private var _now = Date(timeIntervalSince1970: T0)
    private var _pid: Int32? = 100
    private var _specs: [LaunchSpec] = []
    var alive: Set<Int32> = [100, 200]
    var pidAfterSleeps: (count: Int, pid: Int32)?
    private var sleeps = 0
    var now: Date { lock.lock(); defer { lock.unlock() }; return _now }
    var pid: Int32? { get { lock.lock(); defer { lock.unlock() }; return _pid } set { lock.lock(); _pid = newValue; lock.unlock() } }
    var specs: [LaunchSpec] { lock.lock(); defer { lock.unlock() }; return _specs }
    func advance(_ s: TimeInterval) { lock.lock(); _now = _now.addingTimeInterval(s); lock.unlock() }
    func record(_ s: LaunchSpec) { lock.lock(); _specs.append(s); lock.unlock() }
    private func step(_ s: TimeInterval) {
        advance(s)
        lock.lock(); sleeps += 1; let n = sleeps; let rule = pidAfterSleeps; lock.unlock()
        if let rule, n >= rule.count { pid = rule.pid }
    }
    func sleep(_ s: TimeInterval) async {
        step(s)
        await Task.yield()
    }
}

struct FakeLauncher: ProcessLauncher {
    let world: FakeWorld
    var result = LaunchResult(exitCode: 0)
    func run(_ spec: LaunchSpec) async -> LaunchResult { world.record(spec); return result }
}

@MainActor
func makeController(_ w: FakeWorld, result: LaunchResult = LaunchResult(exitCode: 0), binary: String? = "/fake/bin/hermes",
                    chats: Int = 0, launcher: ProcessLauncher? = nil) -> RestartController {
    RestartController(launcher: launcher ?? FakeLauncher(world: w, result: result), clock: { w.now }, sleep: { await w.sleep($0) },
                      readPID: { w.pid }, liveChatCount: { chats }, isAlive: { w.alive.contains($0) }, resolveBinary: { binary }, scheduler: { _ in })
}

@MainActor @Suite struct RestartControllerTests {
    @Test func confirmThenExecute() async {
        let w = FakeWorld(); w.pidAfterSleeps = (2, 200)
        let c = makeController(w)
        #expect(c.phase == .idle)
        #expect(c.tap())
        #expect(c.phase == .confirming)
        w.advance(2)
        c.tick()
        #expect(c.phase == .confirming)
        #expect(c.tap())
        await c.task?.value
        #expect(c.phase == .success)
        #expect(w.specs.count == 1)
        #expect(w.specs[0].executable == "/fake/bin/hermes")
        #expect(w.specs[0].arguments == ["gateway", "restart"])
        #expect(w.specs[0].stdin == "")
        #expect(w.specs[0].path.hasPrefix("/fake/bin:"))
        #expect(w.specs[0].timeout == 120)
    }

    @Test func confirmWindowExpires() {
        let w = FakeWorld(); let c = makeController(w)
        c.tap()
        w.advance(3.1)
        c.tick()
        #expect(c.phase == .idle)
        c.tap()                          // re-arms instead of executing
        #expect(c.phase == .confirming)
        #expect(c.task == nil)
        #expect(w.specs.isEmpty)
    }

    @Test func successFlashReverts() async {
        let w = FakeWorld(); w.pidAfterSleeps = (1, 200)
        let c = makeController(w)
        c.tap(); c.tap(); await c.task?.value
        #expect(c.phase == .success)
        w.advance(3.9); c.tick(); #expect(c.phase == .success)
        w.advance(0.2); c.tick(); #expect(c.phase == .idle)
    }

    @Test func antiDoubleTapAndCooldown() async {
        let w = FakeWorld(); w.pidAfterSleeps = (1, 200)
        let c = makeController(w)
        c.tap(); c.tap(); await c.task?.value
        // The launch finishes in its own task (and restarts the cooldown from its end): wait for it before moving the clock.
        for _ in 0..<1000 where c.launchInFlight { await Task.yield() }
        #expect(!c.launchInFlight)
        #expect(c.isDisabled)
        #expect(!c.tap())                // within 30 s of the attempt
        #expect(w.specs.count == 1)
        w.advance(31); c.tick()
        #expect(!c.isDisabled)
        #expect(c.tap())                 // arms again
        #expect(c.phase == .confirming)
    }

    @Test func disabledWhileRestarting() async {
        let w = FakeWorld()              // pid never changes -> stays restarting until timeout
        let c = makeController(w)
        c.tap(); c.tap()
        await Task.yield()
        #expect(c.isBusy || c.phase != .idle)
        #expect(!c.tap() || c.phase != .confirming)
        await c.task?.value
        #expect(w.specs.count == 1)
    }

    @Test func timeoutFailureSanitised() async {
        let w = FakeWorld()
        let c = makeController(w, result: LaunchResult(exitCode: 0, stderr: "\n  gateway stalled pid 1234567890 here\nmore"))
        c.tap(); c.tap(); await c.task?.value
        #expect(c.phase == .failure("Gateway did not come back"))
        #expect(w.now.timeIntervalSince(Date(timeIntervalSince1970: T0)) >= 90)
        #expect(RestartController.copyCommand == "hermes gateway restart")
    }

    @Test func timeoutWithoutStderr() async {
        let w = FakeWorld(); let c = makeController(w)
        c.tap(); c.tap(); await c.task?.value
        #expect(c.phase == .failure("Gateway did not come back"))
    }

    @Test func earlyFailureOnNonzeroExit() async {
        let w = FakeWorld()
        let c = makeController(w, result: LaunchResult(exitCode: 1, stderr: "boom: no permission"))
        c.tap(); c.tap(); await c.task?.value
        #expect(c.phase == .failure("Restart failed (exit 1)"))
        #expect(w.now.timeIntervalSince(Date(timeIntervalSince1970: T0)) < 10)
    }

    @Test func pidMustBeLive() async {
        let w = FakeWorld(); w.pidAfterSleeps = (1, 300)   // 300 is not alive
        let c = makeController(w)
        c.tap(); c.tap(); await c.task?.value
        if case .failure = c.phase {} else { Issue.record("a dead new PID must not count as success") }
    }

    @Test func binaryNotFoundDoesNothing() async {
        let w = FakeWorld()
        let c = makeController(w, binary: nil)
        c.tap(); c.tap(); await c.task?.value
        #expect(c.phase == .notFound)
        #expect(w.specs.isEmpty)
    }
}

@Suite struct HermesBinaryTests {
    @Test func resolutionOrder() async {
        let hit: @Sendable (Set<String>) -> (String) -> Bool = { set in { set.contains($0) } }
        let home = "/Users/x"
        let r1 = await HermesBinary.resolve(configured: "/cfg/hermes", home: home, isExecutable: hit(["/cfg/hermes", "/opt/homebrew/bin/hermes"]), which: { nil })
        #expect(r1 == "/cfg/hermes")
        let r2 = await HermesBinary.resolve(configured: nil, home: home, isExecutable: hit(["\(home)/.hermes/hermes-agent/.hermes/bin/hermes", "/usr/local/bin/hermes"]), which: { nil })
        #expect(r2 == "\(home)/.hermes/hermes-agent/.hermes/bin/hermes")
        let r3 = await HermesBinary.resolve(configured: "/missing", home: home, isExecutable: hit(["/usr/local/bin/hermes"]), which: { nil })
        #expect(r3 == "/usr/local/bin/hermes")
        let r4 = await HermesBinary.resolve(configured: nil, home: home, isExecutable: hit(["/via/shell/hermes"]), which: { "/via/shell/hermes" })
        #expect(r4 == "/via/shell/hermes")
        let r5 = await HermesBinary.resolve(configured: nil, home: home, isExecutable: hit([]), which: { "/ghost" })
        #expect(r5 == nil)
    }
}
