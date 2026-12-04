import SwiftUI
import AppKit
import PulseCore

enum Theme {
    private static func ns(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
    private static func dyn(_ dark: NSColor, _ light: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light })
    }
    private static func dyn(_ d: UInt32, _ l: UInt32) -> Color { dyn(ns(d), ns(l)) }

    static let accentStart = dyn(0x7BE495, 0x2FA84F)
    static let accentEnd = dyn(0x12B886, 0x0B7A55)
    static let idle = dyn(0x8E8E93, 0x8A8A8E)
    static let thinking = dyn(0x7FB8FF, 0x2F74D9)
    static let problem = dyn(0xFF6B6B, 0xD33A3A)
    static let warn = dyn(0xFFC560, 0xB97800)
    static let ok = dyn(0x5FD38D, 0x1F9D55)
    static let cardFill = dyn(NSColor(white: 1, alpha: 0.05), NSColor(white: 0, alpha: 0.03))
    static let hairline = dyn(NSColor(white: 1, alpha: 0.10), NSColor(white: 0, alpha: 0.09))
    static let textSecondary = Color.secondary
    static let textTertiary = dyn(NSColor(white: 1, alpha: 0.42), NSColor(white: 0, alpha: 0.45))
    static let hoverFill = dyn(NSColor(white: 1, alpha: 0.10), NSColor(white: 0, alpha: 0.06))
    static let pressedFill = dyn(NSColor(white: 1, alpha: 0.05), NSColor(white: 0, alpha: 0.10))
    static let hoverStroke = dyn(NSColor(white: 1, alpha: 0.20), NSColor(white: 0, alpha: 0.14))
    /// Edge hairline: white-tinted only (on glass the edge is bright, never dark).
    static let innerTop = dyn(NSColor(white: 1, alpha: 0.18), NSColor(white: 1, alpha: 0.55))
    static let innerBottom = dyn(NSColor(white: 1, alpha: 0.08), NSColor(white: 1, alpha: 0.25))
    static var focusRing: Color { accentStart.opacity(0.9) }
    /// Chart gridlines: fainter than `hairline`, so the 0% baseline and the dotted pace line stay the strongest guides.
    private static let gridlineNormal = dyn(NSColor(white: 1, alpha: 0.055), NSColor(white: 0, alpha: 0.05))
    private static let gridlineIncreased = dyn(NSColor(white: 1, alpha: 0.12), NSColor(white: 0, alpha: 0.12))
    /// Increase Contrast raises the gridline alpha to about 0.12.
    static func gridline(_ contrast: ColorSchemeContrast) -> Color { contrast == .increased ? gridlineIncreased : gridlineNormal }
    /// Axis label colour: tertiary normally, secondary with Increase Contrast.
    static func axisText(_ contrast: ColorSchemeContrast) -> Color { contrast == .increased ? textSecondary : textTertiary }
    /// Settings switch track when off.
    static let switchOff = dyn(NSColor(white: 1, alpha: 0.16), NSColor(white: 0, alpha: 0.11))
    /// Chart axis labels (9 pt, tertiary).
    static let axisLabel = Font.system(size: 9).monospacedDigit()
    /// Preview-only flat stand-in for glass: translucent, subtle top-to-bottom gradient (the live app uses the system material).
    static var previewGlass: LinearGradient {
        LinearGradient(colors: [dyn(NSColor(white: 1, alpha: 0.16), NSColor(white: 1, alpha: 0.62)), dyn(NSColor(white: 1, alpha: 0.07), NSColor(white: 1, alpha: 0.42))], startPoint: .top, endPoint: .bottom)
    }
    static var accentGradient: LinearGradient { LinearGradient(colors: [accentStart, accentEnd], startPoint: .leading, endPoint: .trailing) }

    static func color(_ s: PulseState) -> Color {
        switch s {
        case .idle: idle
        case .thinking: thinking
        case .working: accentStart
        case .building: accentEnd
        case .problem: problem
        }
    }

    // typography
    static let statusWord = Font.system(size: 13, weight: .bold)
    static let model = Font.system(size: 11)
    static let sectionHeader = Font.system(size: 13, weight: .semibold)
    static let rnTitle = Font.system(size: 14, weight: .medium)
    static let rnDetail = Font.system(size: 11.5)
    static let row = Font.system(size: 12.5)
    static let rowValue = Font.system(size: 11.5).monospacedDigit()
    static let drawerText = Font.system(size: 11).monospacedDigit()
    static let cost = Font.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit()

    // motion
    static let rowSpring = Animation.spring(response: 0.35, dampingFraction: 0.85)
}

enum Radius { static let panel: CGFloat = 18, card: CGFloat = 12, row: CGFloat = 8, pill: CGFloat = 7 }

enum Motion {
    static let hoverIn = Animation.easeOut(duration: 0.12)
    static let hoverOut = Animation.easeOut(duration: 0.18)
    static let lift = Animation.spring(response: 0.28, dampingFraction: 0.72)
    static let press = Animation.spring(response: 0.18, dampingFraction: 0.9)
    static let layout = Animation.spring(response: 0.32, dampingFraction: 0.86)
    static let fade = Animation.easeInOut(duration: 0.22)
    static func pick(_ reduce: Bool, _ a: Animation) -> Animation { reduce ? fade : a }
}
