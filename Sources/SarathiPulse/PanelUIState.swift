import AppKit
import Observation
import PulseCore

/// Transient panel UI state: drawer, toast, entrance token, QA overrides. Hover/press state is NOT kept here.
@MainActor @Observable
final class PanelUIState {
    var drawer = DrawerState()
    private(set) var toastVisible = false
    var entranceToken = 0
    var panelOpen = false
    /// When the panel last opened (nil while closed); number rollers calm down 90 s later.
    private(set) var openedAt: Date?
    /// Tallest the panel may be on the current screen (set by the controller before each placement).
    var maxHeight: CGFloat = PanelSizing.preferredMaxHeight
    var refreshToken = 0
    var settingsOpen = false
    /// Keyboard focus ring: set only by Tab/arrow navigation, cleared on open/close and any mouse activity.
    private(set) var kb = KeyboardFocusModel()
    /// Message shown by the toast ("Copied" by default).
    private(set) var toastText = "Copied"
    @ObservationIgnored private var controls: [(id: String, enabled: Bool, action: () -> Void)] = []
    /// Preview only (`--restart-phase`): display this phase instead of the controller's.
    var restartPhaseOverride: RestartController.Phase?

    @ObservationIgnored private var toast = ToastTimer()
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    /// Set by the panel controller; hides the panel (Esc fallback).
    @ObservationIgnored var closePanel: (() -> Void)?
    /// Set by the panel controller; told the content height (<= 560) so the panel can resize with it.
    @ObservationIgnored var contentHeightChanged: ((CGFloat) -> Void)?
    /// Info-glyph tooltip toast (partial spend note) toggled by clicking the glyph.
    var noteShown = false

    func setPanelOpen(_ open: Bool) {
        guard open != panelOpen else { return }
        panelOpen = open
        openedAt = open ? Date() : nil
        kb.reset()
        if open { entranceToken += 1 }
        else { toastTask?.cancel(); toastVisible = false; noteShown = false }
    }

    // Keyboard navigation (Tab / arrows); controls register in layout order.
    func register(_ id: String, enabled: Bool = true, action: @escaping () -> Void) {
        guard KeyboardPolicy.isKeyboardReachable(id), KeyboardPolicy.isInteractive(id) else { return }   // restart is mouse-only, always
        controls.removeAll { $0.id == id }
        controls.append((id, enabled, action))
    }
    func unregister(_ id: String) { controls.removeAll { $0.id == id } }
    /// A disabled control (a stepper at its limit, Reset with nothing to reset) stays registered but is skipped by Tab.
    func setEnabled(_ id: String, _ enabled: Bool) {
        guard let i = controls.firstIndex(where: { $0.id == id }) else { return }
        controls[i].enabled = enabled
    }
    var focusOrder: [String] { KeyboardPolicy.focusOrder(controls.map(\.id), disabled: Set(controls.filter { !$0.enabled }.map(\.id))) }
    func keyTab(reverse: Bool) { kb.tab(order: focusOrder, reverse: reverse) }
    func keyArrow(forward: Bool) { kb.arrow(order: focusOrder, forward: forward) }
    func mouseActivity() { if kb.focusedID != nil { kb.mouseActivity() } }
    /// Return/Space on the keyboard-focused control.
    func activateFocused() -> Bool {
        guard let id = kb.focusedID, KeyboardPolicy.isKeyboardReachable(id), let c = controls.first(where: { $0.id == id }), c.enabled else { return false }
        c.action(); return true
    }
    func forceKeyboardFocusForPreview(_ id: String) { kb.tab(order: [id]) }

    func toggleDrawer(_ id: String) { drawer.toggle(id) }

    /// Copies a safe, fixed value and shows the "Copied" toast.
    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        showToast("Copied")
        NSAccessibility.post(element: NSApp.mainWindow ?? NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: "Copied", .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    func showToast(_ text: String = "Copied") {
        toastText = text
        toast.show(at: Date.timeIntervalSinceReferenceDate)
        toastVisible = true
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(ToastTimer.duration))
            guard !Task.isCancelled, let self else { return }
            self.toastVisible = self.toast.isVisible(at: Date.timeIntervalSinceReferenceDate)
        }
    }

    /// Preview-only: freezes the toast on screen.
    func forceToastForPreview() { toastVisible = true }

    func apply(_ f: PreviewFlags) {
        if let d = f.drawer { drawer.toggle(d) }
        if f.toast { forceToastForPreview() }
        if f.settings { settingsOpen = true }
        restartPhaseOverride = f.restartPhase.flatMap {
            switch $0 {
            case "confirming": .confirming
            case "restarting": .restarting
            case "success": .success
            case "failure": .failure("Restart failed (exit 1)")
            default: nil
            }
        }
    }
}
