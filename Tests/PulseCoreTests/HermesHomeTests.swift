import Testing
import Foundation
@testable import PulseCore

@Suite struct HermesHomeTests {
    let home = "/Users/x"
    func valid(_ ok: Set<String>) -> (String) -> Bool { { ok.contains($0) } }

    @Test func resolverOrder() {
        let std = "/Users/x/.hermes"
        // --root wins, even when invalid
        var r = HermesHomeResolver.resolve(rootArg: "/qa", saved: "/saved", env: ["HERMES_HOME": "/env"], home: home, isValid: valid(["/saved", "/env", std]))
        #expect(r.root.path == "/qa" && r.source == .argument && !r.isValid)
        // saved > env > standard
        r = HermesHomeResolver.resolve(rootArg: nil, saved: "/saved", env: ["HERMES_HOME": "/env"], home: home, isValid: valid(["/saved", "/env", std]))
        #expect(r.root.path == "/saved" && r.source == .saved && r.isValid)
        r = HermesHomeResolver.resolve(rootArg: nil, saved: "", env: ["HERMES_HOME": "/env"], home: home, isValid: valid(["/env", std]))
        #expect(r.root.path == "/env" && r.source == .environment)
        r = HermesHomeResolver.resolve(rootArg: nil, saved: nil, env: [:], home: home, isValid: valid([std]))
        #expect(r.root.path == std && r.source == .standard && r.isValid)
    }

    @Test func invalidSavedFallsThrough() {
        let std = "/Users/x/.hermes"
        let r = HermesHomeResolver.resolve(rootArg: nil, saved: "/gone", env: ["HERMES_HOME": "/envgone"], home: home, isValid: valid([std]))
        #expect(r.root.path == std && r.source == .standard && r.isValid)
    }

    @Test func missingEverything() {
        let r = HermesHomeResolver.resolve(rootArg: nil, saved: "/gone", env: ["HERMES_HOME": "/envgone"], home: home, isValid: valid([]))
        #expect(r.root.path == "/Users/x/.hermes" && !r.isValid)
    }

    @Test func realValidity() throws {
        #expect(HermesHomeResolver.defaultIsValid(Fx.root.path))
        #expect(!HermesHomeResolver.defaultIsValid("/definitely/not/here"))
        #expect(!HermesHomeResolver.defaultIsValid(Fx.repo.path))   // directory without state.db
    }

    @Test func restartVisibility() {
        let std = ResolvedHome(root: URL(fileURLWithPath: "/Users/x/.hermes"), source: .standard, isValid: true)
        let custom = ResolvedHome(root: URL(fileURLWithPath: "/data/h"), source: .saved, isValid: true)
        let env = ResolvedHome(root: URL(fileURLWithPath: "/data/h"), source: .environment, isValid: true)
        let qa = ResolvedHome(root: URL(fileURLWithPath: "/qa"), source: .argument, isValid: true)
        #expect(HermesHomeResolver.restartVisible(std, home: home))
        #expect(!HermesHomeResolver.restartVisible(custom, home: home))
        #expect(!HermesHomeResolver.restartVisible(env, home: home))
        #expect(HermesHomeResolver.restartVisible(qa, home: home))
    }

    @Test func historyKeyedPerFolder() {
        let a = HermesHomeResolver.historyFileName(root: URL(fileURLWithPath: "/data/a"), home: home)
        let b = HermesHomeResolver.historyFileName(root: URL(fileURLWithPath: "/data/b"), home: home)
        #expect(a != b && a.hasPrefix("spend-") && a.hasSuffix(".json"))
        #expect(a == HermesHomeResolver.historyFileName(root: URL(fileURLWithPath: "/data/a/"), home: home))
        #expect(HermesHomeResolver.historyFileName(root: URL(fileURLWithPath: "/Users/x/.hermes"), home: home) == "spend.json")
    }

    @Test func loginItemMapping() {
        #expect(LoginItemUI.make(.enabled) == LoginItemUI(isOn: true, hint: nil))
        #expect(LoginItemUI.make(.requiresApproval).isOn)
        #expect(LoginItemUI.make(.requiresApproval).hint == "Approve in System Settings > Login Items")
        #expect(!LoginItemUI.make(.notRegistered).isOn && LoginItemUI.make(.notRegistered).hint == nil)
        #expect(!LoginItemUI.make(.notFound).isOn)
    }

    @Test func statusClick() {
        #expect(StatusClick.action(isRightMouseUp: false, isLeftMouseUp: true, control: false) == .toggle)
        #expect(StatusClick.action(isRightMouseUp: true, isLeftMouseUp: false, control: false) == .menu)
        #expect(StatusClick.action(isRightMouseUp: false, isLeftMouseUp: true, control: true) == .menu)
    }

    @Test func accessibilityText() {
        #expect(StatusAccessibility.value(word: "Working", spend: "$1.23", hermesFound: true) == "Working, spend today $1.23")
        #expect(StatusAccessibility.value(word: "Idle", spend: nil, hermesFound: true) == "Idle")
        #expect(StatusAccessibility.value(word: "Idle", spend: "$1", hermesFound: false) == "Hermes not found")
        #expect(StatusAccessibility.hairlineWidth(scale: 2, increasedContrast: true) > StatusAccessibility.hairlineWidth(scale: 2, increasedContrast: false))
    }

    @Test func notFoundSnapshotAndAbout() {
        let s = SnapshotLoader.notFound(now: now0)
        #expect(!s.hermesFound)
        #expect(AboutInfo.credits.contains("makes no network requests") && AboutInfo.version == "1.2.0")
        #expect(pulseCoreVersion == "1.2.0")
        #expect(s.billing == nil && s.billingDisplay == .dollars)
    }
}
