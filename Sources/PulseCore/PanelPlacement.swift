import Foundation
import CoreGraphics

// MARK: Panel placement and sizing (pure parts)

/// Where the panel goes: right-aligned under the status item, 4 pt below the menu bar, clamped to the visible frame.
/// All rects are in AppKit screen coordinates (origin bottom-left).
public enum PanelPlacement {
    public static let margin: CGFloat = 8
    public static let gap: CGFloat = 4

    /// Index of the screen (visible frames) containing the point; nearest one otherwise; 0 for an empty list.
    public static func screenIndex(for p: CGPoint, frames: [CGRect]) -> Int {
        if let i = frames.firstIndex(where: { $0.contains(p) }) { return i }
        var best = 0, bestD = CGFloat.greatestFiniteMagnitude
        for (i, f) in frames.enumerated() {
            let dx = max(f.minX - p.x, 0, p.x - f.maxX), dy = max(f.minY - p.y, 0, p.y - f.maxY)
            let d = dx * dx + dy * dy
            if d < bestD { bestD = d; best = i }
        }
        return best
    }

    /// Panel frame for `size`, anchored by its top-right to the button. The top never moves when only the height changes.
    public static func frame(button: CGRect, size: CGSize, visible: CGRect) -> CGRect {
        let availW = max(0, visible.width - 2 * margin)
        let availH = max(0, visible.height - 2 * margin)
        let w = min(size.width, availW), h = min(size.height, availH)
        var x = button.minX   // left edge lines up with the status item (the dot); clamped below for items near the screen's right edge
        x = min(x, visible.maxX - margin - w)
        x = max(x, visible.minX + margin)
        // Top: just below the button (the menu bar), never above the visible frame minus the margin.
        let top = min(button.minY - gap, visible.maxY)
        var y = top - h
        y = max(y, visible.minY + margin)
        return CGRect(x: x, y: y, width: w, height: h)
    }
}

public enum PanelSizing {
    public static let width: CGFloat = 320
    public static let preferredMaxHeight: CGFloat = 560
    /// Tallest the panel may be on this screen: the preferred cap, but never more than the visible frame minus margins.
    public static func maxHeight(visibleHeight: CGFloat) -> CGFloat {
        max(120, min(preferredMaxHeight, visibleHeight - 2 * PanelPlacement.margin))
    }
    public static func displayHeight(content: CGFloat, maxHeight: CGFloat) -> CGFloat { min(content, maxHeight) }
    /// Height of the scrolling middle when the header and footer (`chrome`, padding included) stay pinned: the middle gets
    /// what is left under `maxHeight`, but never less than a sliver of itself so the panel cannot collapse to chrome only.
    public static func middleHeight(content: CGFloat, chrome: CGFloat, maxHeight: CGFloat) -> CGFloat {
        let minMiddle = min(content, 48)
        return max(0, min(content, max(minMiddle, maxHeight - chrome)))
    }
}

/// Debug flag `--open-panel`: opens the panel ~2 s after launch; honoured only together with `--root` (fixtures).
public enum DebugFlags {
    public static func openPanel(args: [String]) -> Bool { args.contains("--open-panel") && args.contains("--root") }
}
