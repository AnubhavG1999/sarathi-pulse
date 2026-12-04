import Foundation

// MARK: Keyboard focus and keyboard safety (pure parts)

/// Which control shows the keyboard focus ring. The ring is shown for exactly one control, and only after real keyboard
/// navigation (Tab / arrow keys). Opening the panel and any mouse activity clear it. Never derived from the
/// environment's inherited focus value.
public struct KeyboardFocusModel: Equatable, Sendable {
    public private(set) var focusedID: String?
    public init() {}

    /// Panel opened (or closed): no ring anywhere.
    public mutating func reset() { focusedID = nil }
    /// Mouse moved over a control, or a click: the keyboard ring goes away.
    public mutating func mouseActivity() { focusedID = nil }

    /// Tab / Shift-Tab: first control (or last, reversed) when nothing is focused, otherwise next/previous, wrapping.
    public mutating func tab(order: [String], reverse: Bool = false) { move(order: order, forward: !reverse) }
    /// Down/Right arrow = forward, Up/Left arrow = backward; does not wrap.
    public mutating func arrow(order: [String], forward: Bool) { move(order: order, forward: forward, wrap: false) }

    private mutating func move(order: [String], forward: Bool, wrap: Bool = true) {
        guard !order.isEmpty else { focusedID = nil; return }
        guard let cur = focusedID, let i = order.firstIndex(of: cur) else { focusedID = forward ? order.first : order.last; return }
        let n = forward ? i + 1 : i - 1
        if order.indices.contains(n) { focusedID = order[n] } else if wrap { focusedID = forward ? order.first : order.last }
    }
}

/// Which controls the keyboard may ever reach. The gateway restart must only be triggerable by a real mouse click.
public enum KeyboardPolicy {
    public static let mouseOnlyIDs: Set<String> = ["restart"]
    public static func isKeyboardReachable(_ id: String) -> Bool { !mouseOnlyIDs.contains(id) }
    /// The Tab/arrow order with mouse-only controls removed (defence in depth on top of not registering them).
    /// Static, non-interactive rows: never focusable, never hover-highlighted, never copyable.
    public static let nonInteractivePrefixes = ["header.", "health.", "comingUp.row.", "spend.line", "restart.copy.static"]
    public static func isInteractive(_ id: String) -> Bool { !nonInteractivePrefixes.contains { id.hasPrefix($0) } }
    /// Settings controls sit below the footer, so they always come last, in their layout order (`SettingsLogic.controlIDs`),
    /// whatever order they registered in (the budget stepper appears later, when "Show daily budget" is switched on).
    /// `disabled` ids (a stepper button at its limit, Reset with nothing to reset) are skipped: they show no focus ring.
    public static func focusOrder(_ ids: [String], disabled: Set<String> = []) -> [String] {
        let reachable = ids.filter { isKeyboardReachable($0) && isInteractive($0) && !disabled.contains($0) }
        let settings = reachable.filter { $0.hasPrefix("settings.") }
        guard !settings.isEmpty else { return reachable }
        func rank(_ id: String) -> Int { SettingsLogic.controlIDs.firstIndex(of: id) ?? SettingsLogic.controlIDs.count }
        let ordered = settings.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
        return reachable.filter { !$0.hasPrefix("settings.") } + ordered
    }
    /// RestartPill's guard: act only on a physical left mouse-up (never a key event or synthesized activation).
    public static func isRealMouseUp(isLeftMouseUp: Bool) -> Bool { isLeftMouseUp }
}
