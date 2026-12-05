import Testing
import Foundation
@testable import PulseCore

@Suite struct ChildEnvAndCommandTests {
    @Test func childEnvPinsHermesHome() {
        let env = SystemLauncher.childEnvironment(base: ["HERMES_HOME": "/tmp/evil", "HERMES_ROOT": "/tmp/evil", "PATH": "x"], path: "p", home: "/Users/me")
        #expect(env["HERMES_HOME"] == "/Users/me/.hermes" && env["HERMES_ROOT"] == nil && env["PATH"] == "p")
    }
    @Test func bundleLookupInsideExcludedFolderRejected() {
        let inside = URL(fileURLWithPath: "/tmp/pulse-chosen/Hermes.app")
        let ok = URL(fileURLWithPath: "/Applications/Hermes.app")
        let root = URL(fileURLWithPath: "/Users/x/.hermes")
        #expect(HermesApp.resolve(bundleLookup: { inside }, root: root, home: "/Users/x", env: [:], excludedFolders: ["/tmp/pulse-chosen"], isRealPackage: { _ in false }) == nil)
        #expect(HermesApp.resolve(bundleLookup: { inside }, root: root, home: "/Users/x", env: [:], excludedFolders: ["", "/tmp/other"], isRealPackage: { _ in false }) == inside)
        #expect(HermesApp.resolve(bundleLookup: { ok }, root: root, home: "/Users/x", env: [:], excludedFolders: ["/tmp/pulse-chosen"], isRealPackage: { _ in false }) == ok)
    }
    @Test func dashCOnlyForShells() {
        for c in ["claude -c", "python3 -c print(1)", "tool -vc", "claude -p hi"] { #expect(!Sanitizer.isShellWrapper(c), "\(c)") }
        for c in ["sh -c x", "/bin/bash -lc x", "zsh -ic x", "cd", "bash -lc cd /x"] { #expect(Sanitizer.isShellWrapper(c), "\(c)") }
    }
    @Test func cdPrefixStrippedAndNamed() throws {
        #expect(Sanitizer.effectiveCommand("cd ~/proj && npm run dev") == "npm run dev")
        #expect(Sanitizer.effectiveCommand("(cd /x; claude -p hi)") == "claude -p hi")
        #expect(Sanitizer.effectiveCommand("{ cd /x; claude -p hi; }") == "claude -p hi")
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("procs-\(UUID().uuidString).json")
        try Data(#"[{"command":"cd ~/proj && npm run dev","status":"running"},{"command":"cd ~/.hermes/cache/scratch/pulse-hook; claude -p x","status":"running"},{"command":"cd","status":"running"},{"command":"bash -lc foo","status":"running"}]"#.utf8).write(to: u)
        defer { try? FileManager.default.removeItem(at: u) }
        // 1.2.1: the running `cd` and `bash -lc` entries count as Working under the generic name "script".
        #expect((readProcesses(u, now: Date()).value ?? []).map(\.name) == ["npm", "claude", "script", "script"])
        let rows = ProcessScanner.parsePS("""
        100 09:15 cd /Users/x/pulse-hook; claude -p build
        101 00:30 cd
        102 00:30 claude -c
        """)
        let b = ProcessScanner.builds(from: rows, selfPID: 1, home: "/Users/x", cwd: { _ in "/Users/x/pulse-hook" })
        #expect(Set(b.map(\.id)) == [100, 102])
    }
    @Test func dryRunFailsFastUnlessQA() async {
        let spec = LaunchSpec(executable: "/dry-run/hermes", arguments: [], stdin: "", path: "/bin", timeout: 1)
        #expect(await GuardedLauncher(allowReal: { true }).run(spec).exitCode == 1)
        #expect(await GuardedLauncher(allowReal: { false }, dryRunSucceeds: true).run(spec).exitCode == 0)
    }
}
