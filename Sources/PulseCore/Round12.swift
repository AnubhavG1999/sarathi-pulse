import CoreGraphics

// MARK: Round 12: keyboard safety + panel sizing (pure parts)

/// Which controls the keyboard may ever reach. The gateway restart must only be triggerable by a real mouse click.
public enum KeyboardPolicy {
    public static let mouseOnlyIDs: Set<String> = ["restart"]
    public static func isKeyboardReachable(_ id: String) -> Bool { !mouseOnlyIDs.contains(id) }
    /// The Tab/arrow order with mouse-only controls removed (defence in depth on top of not registering them).
    /// Static, non-interactive rows: never focusable, never hover-highlighted, never copyable (round 13).
    public static let nonInteractivePrefixes = ["header.", "health.", "comingUp.row.", "spend.line", "restart.copy.static"]
    public static func isInteractive(_ id: String) -> Bool { !nonInteractivePrefixes.contains { id.hasPrefix($0) } }
    public static func focusOrder(_ ids: [String]) -> [String] { ids.filter { isKeyboardReachable($0) && isInteractive($0) } }
    /// RestartPill's guard: act only on a physical left mouse-up (never a key event or synthesized activation).
    public static func isRealMouseUp(isLeftMouseUp: Bool) -> Bool { isLeftMouseUp }
}

public enum PanelSizing {
    public static let width: CGFloat = 320
    public static let preferredMaxHeight: CGFloat = 560
    /// Tallest the panel may be on this screen: the preferred cap, but never more than the visible frame minus margins.
    public static func maxHeight(visibleHeight: CGFloat) -> CGFloat {
        max(120, min(preferredMaxHeight, visibleHeight - 2 * PanelPlacement.margin))
    }
    public static func displayHeight(content: CGFloat, maxHeight: CGFloat) -> CGFloat { min(content, maxHeight) }
}
