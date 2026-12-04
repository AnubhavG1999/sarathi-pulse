import Testing
@testable import PulseCore

@Suite struct FocusOrderTests {
    @Test func focusOrderOnlyInteractiveIDs() {
        let ids = ["header.cost", "rightNow", "section.helpers", "helpers.row.0", "comingUp.row.0", "health.gateway", "restart", "health.cron", "spend.line", "footer.hermes"]
        #expect(KeyboardPolicy.focusOrder(ids) == ["rightNow", "section.helpers", "helpers.row.0", "footer.hermes"])
    }
    @Test func restartStillMouseOnly() {
        #expect(!KeyboardPolicy.isKeyboardReachable("restart"))
        #expect(KeyboardPolicy.isInteractive("restart"))
    }
    @Test func windowDumpExtra() {
        let l = WindowDump.report(isOpaque: false, backgroundAlpha: 0, hasShadow: false, styleMask: 0, frameSubviews: [], extra: ["glassCornerRadius=18.0"])
        #expect(l.contains("hasShadow=false") && l.hasSuffix("glassCornerRadius=18.0"))
    }
}
