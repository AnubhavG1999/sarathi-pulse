import Testing
import Foundation
@testable import PulseCore

@Suite struct Round15FolderTests {
    func mk(_ d: URL, _ name: String, dir: Bool = false, body: String = "x") -> URL {
        let u = d.appendingPathComponent(name)
        if dir { try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true) } else { try? body.write(to: u, atomically: true, encoding: .utf8) }
        return u
    }

    @Test func logsPlainDirectoryOnly() throws {
        let d = tempDir(); defer { try? FileManager.default.removeItem(at: d) }
        let logs = mk(d, "logs", dir: true)
        #expect(FolderChecks.isPlainDirectory(logs))
        let file = mk(d, "plain.txt")
        #expect(!FolderChecks.isPlainDirectory(file))
        let cmd = mk(d, "run.command", body: "#!/bin/sh\n")
        #expect(!FolderChecks.isPlainDirectory(cmd))
        let app = mk(d, "Evil.app", dir: true)
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        #expect(!FolderChecks.isPlainDirectory(app))   // a package
        let link = d.appendingPathComponent("logs-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: app)
        #expect(!FolderChecks.isPlainDirectory(link))  // symlink to an .app
        let link2 = d.appendingPathComponent("logs-link2")
        try FileManager.default.createSymbolicLink(at: link2, withDestinationURL: logs)
        #expect(!FolderChecks.isPlainDirectory(link2)) // even a symlink to a plain directory
        let link3 = d.appendingPathComponent("cmd-link")
        try FileManager.default.createSymbolicLink(at: link3, withDestinationURL: cmd)
        #expect(!FolderChecks.isPlainDirectory(link3))
        #expect(!FolderChecks.isPlainDirectory(d.appendingPathComponent("missing")))
        #expect(LogsFolder.unavailableMessage == "Logs folder not available")
    }

    @Test func realAppPackage() throws {
        let d = tempDir(); defer { try? FileManager.default.removeItem(at: d) }
        let app = mk(d, "Hermes.app", dir: true)
        #expect(FolderChecks.isRealAppPackage(app))
        let link = d.appendingPathComponent("Link.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: app)
        #expect(!FolderChecks.isRealAppPackage(link))
        #expect(!FolderChecks.isRealAppPackage(mk(d, "File.app")))
        #expect(!FolderChecks.isRealAppPackage(mk(d, "plaindir", dir: true)))
    }

    @Test func hermesAppFallbackOnlyForStandardRoot() {
        let std = URL(fileURLWithPath: "/Users/x/.hermes")
        let custom = URL(fileURLWithPath: "/Volumes/other/hermes")
        let yes: (URL) -> Bool = { _ in true }
        #expect(HermesApp.resolve(bundleLookup: { nil }, root: std, home: "/Users/x", env: [:], isRealPackage: yes) != nil)
        #expect(HermesApp.resolve(bundleLookup: { nil }, root: custom, home: "/Users/x", env: [:], isRealPackage: yes) == nil)
        #expect(HermesApp.resolve(bundleLookup: { nil }, root: std, home: "/Users/x", env: ["HERMES_ROOT": "/tmp/z"], isRealPackage: yes) == nil)
        #expect(HermesApp.resolve(bundleLookup: { nil }, root: std, home: "/Users/x", env: [:], isRealPackage: { _ in false }) == nil)
        let b = URL(fileURLWithPath: "/Applications/Hermes.app")
        #expect(HermesApp.resolve(bundleLookup: { b }, root: custom, home: "/Users/x", env: [:], isRealPackage: { _ in false }) == b)
    }

    @Test func savedFolderStale() {
        #expect(!SavedFolder.isStale(saved: nil))
        #expect(!SavedFolder.isStale(saved: ""))
        #expect(SavedFolder.isStale(saved: "/definitely/not/here"))
        #expect(!SavedFolder.isStale(saved: Fx.root.path))
        #expect(SavedFolder.invalidMessage == "Saved Hermes folder not found, using the default")
    }

    @Test func restartHintText() {
        #expect(StatusAccessibility.restartHint == "Requires a mouse click to confirm; not available with the keyboard.")
    }
}

@Suite struct Round15BinaryTests {
    let home = "/Users/x"
    func hit(_ s: Set<String>) -> (String) -> Bool { { s.contains($0) } }

    @Test func configuredMustBeNamedHermes() async {
        let r = await HermesBinary.resolve(configured: "/cfg/evil", home: home, isExecutable: hit(["/cfg/evil"]), which: { nil })
        #expect(r == nil)
        let ok = await HermesBinary.resolve(configured: "/cfg/hermes", home: home, isExecutable: hit(["/cfg/hermes"]), which: { nil })
        #expect(ok == "/cfg/hermes")
    }
    @Test func configuredNotInsideChosenFolderOrHermesHome() async {
        let r = await HermesBinary.resolve(configured: "/Vol/chosen/bin/hermes", home: home, excludedFolders: ["/Vol/chosen", ""],
                                           isExecutable: hit(["/Vol/chosen/bin/hermes"]), which: { nil })
        #expect(r == nil)
        let r2 = await HermesBinary.resolve(configured: "/hh/hermes", home: home, excludedFolders: ["", "/hh"], isExecutable: hit(["/hh/hermes"]), which: { nil })
        #expect(r2 == nil)
        // a path that only shares a name prefix is fine
        let r3 = await HermesBinary.resolve(configured: "/Vol/chosen2/hermes", home: home, excludedFolders: ["/Vol/chosen"], isExecutable: hit(["/Vol/chosen2/hermes"]), which: { nil })
        #expect(r3 == "/Vol/chosen2/hermes")
        // HERMES_HOME equal to the default root does not exclude the default install
        let r4 = await HermesBinary.resolve(configured: nil, home: home, excludedFolders: ["/Users/x/.hermes"],
                                            isExecutable: hit(["/Users/x/.hermes/hermes-agent/.hermes/bin/hermes"]), which: { nil })
        #expect(r4 == "/Users/x/.hermes/hermes-agent/.hermes/bin/hermes")
    }
    @Test func loginShellOnlyWhenAllowedAndNamedHermes() async {
        let off = await HermesBinary.resolve(configured: nil, home: home, allowLoginShell: false, isExecutable: hit(["/via/hermes"]), which: { "/via/hermes" })
        #expect(off == nil)
        let bad = await HermesBinary.resolve(configured: nil, home: home, isExecutable: hit(["/via/other"]), which: { "/via/other" })
        #expect(bad == nil)
        let on = await HermesBinary.resolve(configured: nil, home: home, isExecutable: hit(["/via/hermes"]), which: { "/via/hermes" })
        #expect(on == "/via/hermes")
    }
    @Test func defaultExecutableCheckRejectsDirsAndPlainFiles() throws {
        let d = tempDir(); defer { try? FileManager.default.removeItem(at: d) }
        let dir = d.appendingPathComponent("hermes"); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        #expect(!HermesBinary.defaultIsExecutable(dir.path))
        let f = d.appendingPathComponent("h2"); try "x".write(to: f, atomically: true, encoding: .utf8)
        #expect(!HermesBinary.defaultIsExecutable(f.path))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.path)
        #expect(HermesBinary.defaultIsExecutable(f.path))
    }
}

private struct SpyLauncher: ProcessLauncher {
    let hits: Counter
    func run(_ spec: LaunchSpec) async -> LaunchResult { hits.bump(); return LaunchResult(exitCode: 0) }
}
private final class Counter: @unchecked Sendable { private let l = NSLock(); private var n = 0; func bump() { l.lock(); n += 1; l.unlock() }; var value: Int { l.lock(); defer { l.unlock() }; return n } }

@Suite struct Round15LauncherTests {
    func spec(_ exe: String) -> LaunchSpec { LaunchSpec(executable: exe, arguments: ["gateway", "restart"], stdin: "", path: "/usr/bin", timeout: 5) }

    @Test func dryRunPathNeverReachesRealLauncher() async {
        let c = Counter()
        let g = GuardedLauncher(allowReal: { true }, dryRunSucceeds: true, real: SpyLauncher(hits: c))
        let r = await g.run(spec("/dry-run/hermes"))
        #expect(r.exitCode == 0); #expect(c.value == 0)
    }
    @Test func realPathRunsOnlyWhenStillAllowed() async {
        let c = Counter()
        _ = await GuardedLauncher(allowReal: { true }, real: SpyLauncher(hits: c)).run(spec("/opt/homebrew/bin/hermes"))
        #expect(c.value == 1)
        let r = await GuardedLauncher(allowReal: { false }, real: SpyLauncher(hits: c)).run(spec("/opt/homebrew/bin/hermes"))
        #expect(c.value == 1); #expect(r.exitCode != 0)
    }
}

@Suite struct Round15PruneTests {
    @Test func prunesOnlyOldSpendHashFiles() throws {
        let d = tempDir(); defer { try? FileManager.default.removeItem(at: d) }
        let fm = FileManager.default
        func touch(_ n: String, daysAgo: Double) -> URL {
            let u = d.appendingPathComponent(n); fm.createFile(atPath: u.path, contents: Data("{}".utf8))
            try? fm.setAttributes([.modificationDate: Date().addingTimeInterval(-daysAgo * 86400)], ofItemAtPath: u.path)
            return u
        }
        let old = touch("spend-aaaa.json", daysAgo: 45), recent = touch("spend-bbbb.json", daysAgo: 5)
        let cur = touch("spend-cccc.json", daysAgo: 90), legacy = touch("spend.json", daysAgo: 90), other = touch("notes.txt", daysAgo: 90)
        SpendHistoryStore.prune(directory: d, keeping: cur)
        #expect(!fm.fileExists(atPath: old.path))
        for u in [recent, cur, legacy, other] { #expect(fm.fileExists(atPath: u.path)) }
        SpendHistoryStore.prune(directory: d.appendingPathComponent("nope"), keeping: cur)   // never raises
    }
    @Test func saveTriggersPrune() throws {
        let d = tempDir(); defer { try? FileManager.default.removeItem(at: d) }
        let old = d.appendingPathComponent("spend-dead.json"); FileManager.default.createFile(atPath: old.path, contents: Data("{}".utf8))
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-40 * 86400)], ofItemAtPath: old.path)
        #expect(SpendHistoryStore(url: d.appendingPathComponent("spend-live.json")).save(SpendLedgerState()))
        #expect(!FileManager.default.fileExists(atPath: old.path))
    }
}

@Suite struct Round15MinimalRootTests {
    @Test func rootWithOnlyStateDB() async throws {
        let d = tempDir(); defer { try? FileManager.default.removeItem(at: d) }
        _ = makeDB(sqlFile: Fx.root.appendingPathComponent("state.sql"), in: d, wal: false)
        let names = try FileManager.default.contentsOfDirectory(atPath: d.path).filter { !$0.hasPrefix("state.db") }
        #expect(names.isEmpty)
        let l = SnapshotLoader(paths: HermesPaths(root: d), calendar: utcCal(), ps: { "" }, cwd: { _ in nil }, isAlive: { _ in false }, selfPID: 99, home: "/Users/x")
        let s = await l.load(now: now0)
        #expect(s.hermesFound)
        #expect(s.graph.value == nil)          // no logs/sarathi-graph.log: the Recalls row is hidden
        #expect(s.lockedCount == nil)          // no locked list: row hidden
        #expect(s.cron.value == nil)           // no cron/jobs.json
        #expect(s.processes.value?.isEmpty ?? true)
        #expect(s.pulse == nil && s.auto == nil && s.builds.isEmpty)
        _ = s.derived.state
        // a second poll (cached/gated reads) must not crash either
        _ = await l.load(now: now0.addingTimeInterval(30))
    }
}
