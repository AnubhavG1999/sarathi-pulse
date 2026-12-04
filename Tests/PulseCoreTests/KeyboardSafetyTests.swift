import Testing
import CoreGraphics
@testable import PulseCore

@Suite struct KeyboardSafetyTests {
    private let ids = ["header.cost", "rightNow", "helpers", "restart", "footer.quit"]

    @Test func restartIsNeverKeyboardReachable() {
        #expect(!KeyboardPolicy.isKeyboardReachable("restart"))
        #expect(KeyboardPolicy.isKeyboardReachable("rightNow"))
        #expect(!KeyboardPolicy.focusOrder(ids).contains("restart"))
    }
    @Test func tabAndArrowsNeverLandOnRestart() {
        let order = KeyboardPolicy.focusOrder(ids)
        var m = KeyboardFocusModel()
        for _ in 0..<(order.count * 3) { m.tab(order: order); #expect(m.focusedID != "restart") }
        for _ in 0..<(order.count * 3) { m.tab(order: order, reverse: true); #expect(m.focusedID != "restart") }
        m.reset()
        for _ in 0..<order.count + 2 { m.arrow(order: order, forward: true); #expect(m.focusedID != "restart") }
        for _ in 0..<order.count + 2 { m.arrow(order: order, forward: false); #expect(m.focusedID != "restart") }
    }
    @Test func keyboardActivationCannotTargetRestart() {
        // Even a (hypothetically) forced focus on the restart id is rejected by the activation guard.
        var m = KeyboardFocusModel()
        m.tab(order: ["restart"])
        #expect(m.focusedID == "restart")
        let id = m.focusedID!
        #expect(!KeyboardPolicy.isKeyboardReachable(id))        // PanelUIState.activateFocused checks exactly this first
    }
    @Test func restartPillActsOnlyOnRealMouseUp() {
        #expect(KeyboardPolicy.isRealMouseUp(isLeftMouseUp: true))
        #expect(!KeyboardPolicy.isRealMouseUp(isLeftMouseUp: false))   // key-down / nil event / synthesized activation
    }
}

@Suite struct PanelSizingTests {
    @Test func widthIs320() { #expect(PanelSizing.width == 320 && PanelPlacement.gap == 4) }
    @Test func tallScreenCapsAt560() { #expect(PanelSizing.maxHeight(visibleHeight: 900) == 560) }
    @Test func shortScreenClampsToVisibleMinusMargins() {
        #expect(PanelSizing.maxHeight(visibleHeight: 500) == 484)
        #expect(PanelSizing.displayHeight(content: 700, maxHeight: 484) == 484)
        #expect(PanelSizing.displayHeight(content: 300, maxHeight: 484) == 300)
    }
    @Test func swiftUIHeightMatchesWindowHeight() {
        let visible = CGRect(x: 0, y: 0, width: 1200, height: 500)
        let maxH = PanelSizing.maxHeight(visibleHeight: visible.height)
        let content = PanelSizing.displayHeight(content: 640, maxHeight: maxH)
        let f = PanelPlacement.frame(button: CGRect(x: 1000, y: 500, width: 60, height: 24), size: CGSize(width: 320, height: content), visible: visible)
        #expect(f.height == content)     // window never shorter than the SwiftUI content: nothing is clipped
    }
    @Test func pinnedChromeMiddleScrollsWithinMax() {
        // Tall content: chrome stays, the middle gets the rest, total == max height (never past the screen).
        let chrome: CGFloat = 110, maxH = PanelSizing.maxHeight(visibleHeight: 500)
        let mid = PanelSizing.middleHeight(content: 1200, chrome: chrome, maxHeight: maxH)
        #expect(mid + chrome == maxH)
        // Short content: natural height, no scrolling.
        #expect(PanelSizing.middleHeight(content: 200, chrome: chrome, maxHeight: maxH) == 200)
        // Absurdly short screen: the middle keeps a sliver instead of collapsing to zero.
        #expect(PanelSizing.middleHeight(content: 600, chrome: chrome, maxHeight: 120) == 48)
        #expect(PanelSizing.middleHeight(content: 20, chrome: chrome, maxHeight: 120) == 20)
    }
}
