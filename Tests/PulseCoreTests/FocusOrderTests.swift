import Testing
@testable import PulseCore

@Suite struct FocusOrderTests {
    @Test func focusOrderOnlyInteractiveIDs() {
        let ids = ["header.cost", "rightNow", "section.helpers", "helpers.row.0", "comingUp.row.0", "health.gateway", "restart", "health.cron", "spend.line", "footer.hermes"]
        #expect(KeyboardPolicy.focusOrder(ids) == ["rightNow", "section.helpers", "helpers.row.0", "footer.hermes"])
    }
    @Test func disabledControlsAreSkippedByTab() {
        // A stepper button at its limit (and Reset with nothing to reset) shows no focus ring, so Tab must not land on it.
        let ids = ["footer.hermes", "footer.settings", "settings.budget", "settings.budget.minus", "settings.budget.plus", "settings.folder.reset"]
        let order = KeyboardPolicy.focusOrder(ids, disabled: ["settings.budget.minus", "settings.folder.reset"])
        #expect(order == ["footer.hermes", "footer.settings", "settings.budget", "settings.budget.plus"])
        var kb = KeyboardFocusModel()
        kb.tab(order: order); kb.tab(order: order); kb.tab(order: order)
        kb.tab(order: order)
        #expect(kb.focusedID == "settings.budget.plus")
        kb.tab(order: order)
        #expect(kb.focusedID == "footer.hermes")                         // wraps without visiting the disabled ones
        #expect(KeyboardPolicy.focusOrder(ids) == KeyboardPolicy.focusOrder(ids, disabled: []))
    }
    @Test func restartStillMouseOnly() {
        #expect(!KeyboardPolicy.isKeyboardReachable("restart"))
        #expect(KeyboardPolicy.isInteractive("restart"))
    }
    @Test func settingsControlsComeLastInLayoutOrder() {
        // Registration order is whatever onAppear produced (the budget stepper appears later, when its switch turns on).
        let ids = ["footer.hermes", "settings.folder.choose", "settings.budget", "footer.settings", "settings.budget.plus",
                   "settings.budget.minus", "restart", "settings.login", "health.cron", "settings.folder.reset", "settings.animate", "settings.menubar"]
        #expect(KeyboardPolicy.focusOrder(ids) == ["footer.hermes", "footer.settings", "settings.budget", "settings.budget.minus",
                                                   "settings.budget.plus", "settings.menubar", "settings.animate", "settings.login",
                                                   "settings.folder.choose", "settings.folder.reset"])
    }
    @Test func everySettingsControlIsKeyboardReachable() {
        for id in SettingsLogic.controlIDs {
            #expect(KeyboardPolicy.isKeyboardReachable(id) && KeyboardPolicy.isInteractive(id))
        }
        #expect(Set(SettingsLogic.controlIDs).count == SettingsLogic.controlIDs.count)
        #expect(SettingsLogic.controlIDs.contains("settings.folder.choose") && SettingsLogic.controlIDs.contains("settings.folder.reset"))
        #expect(!SettingsLogic.controlIDs.contains { $0.contains("restart") || $0.contains("gateway") })
    }
    @Test func tabWalksSettingsWithoutRestartAndWraps() {
        let order = KeyboardPolicy.focusOrder(["footer.quit", "settings.login", "restart", "footer.settings", "settings.budget"])
        #expect(order == ["footer.quit", "footer.settings", "settings.budget", "settings.login"])
        var m = KeyboardFocusModel()
        var seen: [String] = []
        for _ in 0..<order.count { m.tab(order: order); seen.append(m.focusedID!) }
        #expect(seen == order)
        m.tab(order: order)
        #expect(m.focusedID == "footer.quit")                          // wraps from the last setting to the top
        m.reset(); m.arrow(order: order, forward: false)
        #expect(m.focusedID == "settings.login")
    }
    @Test func unknownSettingsIDsKeepTheirOrderAfterKnownOnes() {
        #expect(KeyboardPolicy.focusOrder(["settings.zeta", "settings.alpha", "settings.budget"]) == ["settings.budget", "settings.zeta", "settings.alpha"])
    }
    @Test func windowDumpExtra() {
        let l = WindowDump.report(isOpaque: false, backgroundAlpha: 0, hasShadow: false, styleMask: 0, frameSubviews: [], extra: ["glassCornerRadius=18.0"])
        #expect(l.contains("hasShadow=false") && l.hasSuffix("glassCornerRadius=18.0"))
    }
}
