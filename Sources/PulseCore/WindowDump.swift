import Foundation

// MARK: Preview backdrop, window debug report, contrast math

public enum PreviewBackdrop: String, Sendable, CaseIterable { case light, dark, photo }

/// `--dump-window` / `SARATHI_DUMP_WINDOW=1`: debug switch for the host-window report.
public enum WindowDump {
    public static func enabled(args: [String], env: [String: String]) -> Bool {
        args.contains("--dump-window") || env["SARATHI_DUMP_WINDOW"] == "1"
    }
    public static func report(isOpaque: Bool, backgroundAlpha: Double?, hasShadow: Bool, styleMask: UInt, frameSubviews: [String], extra: [String] = []) -> String {
        let a = backgroundAlpha.map { String(format: "%.2f", $0) } ?? "nil"
        return "window isOpaque=\(isOpaque) backgroundAlpha=\(a) hasShadow=\(hasShadow) styleMask=0x\(String(styleMask, radix: 16)) frameSubviews=[\(frameSubviews.joined(separator: ", "))]" + (extra.isEmpty ? "" : " " + extra.joined(separator: " "))
    }
    /// True when the state is the transparent one the panel needs.
    public static func isTransparent(isOpaque: Bool, backgroundAlpha: Double?) -> Bool { !isOpaque && (backgroundAlpha ?? 1) == 0 }
}

/// WCAG 2.x contrast on grey levels (sRGB 0...1).
public enum Contrast {
    public static func luminance(_ g: Double) -> Double { g <= 0.03928 ? g / 12.92 : pow((g + 0.055) / 1.055, 2.4) }
    public static func composite(fg: Double, alpha: Double, over bg: Double) -> Double { fg * alpha + bg * (1 - alpha) }
    public static func ratio(_ a: Double, _ b: Double) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}
