import Foundation
import CoreGraphics

// MARK: Chart axes and callout layout (pure; the views only draw what these return)

/// Where the latest reading sits relative to the even-pace diagonal.
public enum PaceStatus: Sendable, Equatable {
    case above, on, below

    /// Within `tolerance` percentage points of pace counts as on pace, so a reading that hugs the diagonal does not flicker.
    public static func of(used: Double, pace: Double, tolerance: Double = 2) -> PaceStatus {
        guard used.isFinite, pace.isFinite else { return .on }
        if used > pace + tolerance { return .above }
        if used < pace - tolerance { return .below }
        return .on
    }

    /// "above pace" / "on pace" / "below pace" (VoiceOver).
    public var phrase: String {
        switch self {
        case .above: "above pace"
        case .on: "on pace"
        case .below: "below pace"
        }
    }
}

public struct AxisTick: Sendable, Equatable {
    /// 0...1 along the axis (x: left to right; y: 0 = 0%, 1 = 100%).
    public var fraction: Double
    public var label: String?
    public init(fraction: Double, label: String? = nil) { self.fraction = fraction; self.label = label }
}

public struct TimeAxis: Sendable, Equatable {
    /// Boundary ticks (midnights for a multi-day window, whole hours otherwise).
    public var ticks: [Double]
    /// Labels: one per full day (centred in the day) for a multi-day window, one per hour tick otherwise.
    public var labels: [AxisTick]
    public init(ticks: [Double] = [], labels: [AxisTick] = []) { self.ticks = ticks; self.labels = labels }
}

/// A label that fits on the axis: its index in the input and its clamped centre x.
public struct PlacedLabel: Sendable, Equatable {
    public var index: Int
    public var x: CGFloat
    public init(index: Int, x: CGFloat) { self.index = index; self.x = x }
}

public enum ChartAxis {
    /// Gridlines every 25%; labels only where they are at least `minLabelSpacing` points apart (0/50/100 on a short plot).
    /// `plotHeight` is the drawable span between the 0% and 100% lines.
    public static func percentTicks(plotHeight: CGFloat, minLabelSpacing: CGFloat = 18) -> [AxisTick] {
        let steps = [0.0, 25, 50, 75, 100]
        let every: Int = plotHeight / 4 >= minLabelSpacing ? 1 : (plotHeight / 2 >= minLabelSpacing ? 2 : 4)
        return steps.enumerated().map { i, v in AxisTick(fraction: v / 100, label: i % every == 0 ? percentLabel(v) : nil) }
    }

    /// "0%", "50%", "100%".
    public static func percentLabel(_ v: Double) -> String { "\(Int(v.rounded()))%" }

    /// Day boundaries and weekday labels for a window longer than two days; hour ticks for shorter ones (a 5 hour session).
    /// Uses the given calendar's time zone and the locale's weekday names / hour style.
    public static func timeAxis(domain: ClosedRange<Date>, calendar: Calendar = .current, locale: Locale = .current) -> TimeAxis {
        let lo = domain.lowerBound, hi = domain.upperBound
        let span = hi.timeIntervalSince(lo)
        guard span > 0 else { return TimeAxis() }
        func frac(_ d: Date) -> Double { d.timeIntervalSince(lo) / span }
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)

        if span > 2 * 86_400 {
            // Midnights inside the window (at most 60, defensive).
            var mids: [Date] = []
            var d = calendar.startOfDay(for: lo)
            // Snap every step back to the start of its day: where DST begins at 00:00 (America/Santiago, Havana, Beirut)
            // the first midnight is 01:00, and adding a day to it would keep every later tick an hour late.
            func nextMidnight(after d: Date) -> Date? { calendar.date(byAdding: .day, value: 1, to: d).map { calendar.startOfDay(for: $0) } }
            if d < lo, let n = nextMidnight(after: d) { d = n }
            while d <= hi, mids.count < 60 {
                mids.append(d)
                guard let n = nextMidnight(after: d), n > d else { break }
                d = n
            }
            let stride = max(1, Int((Double(mids.count) / 8).rounded(.up)))
            var labels: [AxisTick] = []
            // A label for each full day only (two partial "Wed" at both ends would read as a mistake).
            for (i, m) in mids.enumerated() where i % stride == 0 {
                guard let next = nextMidnight(after: m), next <= hi else { continue }
                let mid = m.addingTimeInterval(next.timeIntervalSince(m) / 2)
                labels.append(AxisTick(fraction: frac(mid), label: m.formatted(style.weekday(.abbreviated))))
            }
            let ticks = mids.map(frac).filter { $0 > 0.001 && $0 < 0.999 }
            return TimeAxis(ticks: ticks, labels: labels)
        }

        // Whole hours, at a stride that keeps it to 6 or fewer.
        let hours = span / 3600
        let step = [1, 2, 3, 4, 6, 12].first { hours / Double($0) <= 6 } ?? 24
        var comps = calendar.dateComponents([.year, .month, .day, .hour], from: lo)
        comps.minute = 0; comps.second = 0
        guard var h = calendar.date(from: comps) else { return TimeAxis() }
        if h < lo, let n = calendar.date(byAdding: .hour, value: 1, to: h) { h = n }
        var ticks: [Double] = [], labels: [AxisTick] = []
        var guardCount = 0
        while h <= hi, guardCount < 100 {
            guardCount += 1
            if calendar.component(.hour, from: h) % step == 0 {
                let f = frac(h)
                if f > 0.001 && f < 0.999 {
                    ticks.append(f)
                    labels.append(AxisTick(fraction: f, label: h.formatted(style.hour(.defaultDigits(amPM: .abbreviated)))))
                }
            }
            guard let n = calendar.date(byAdding: .hour, value: 1, to: h) else { break }
            h = n
        }
        return TimeAxis(ticks: ticks, labels: labels)
    }

    /// Centre x for a label (or callout) of `width` around `x`, kept fully inside 0...`plotWidth`.
    public static func clampCenter(_ x: CGFloat, width: CGFloat, plotWidth: CGFloat) -> CGFloat {
        let half = width / 2
        guard plotWidth > width else { return plotWidth / 2 }
        return min(max(x, half), plotWidth - half)
    }

    /// Clamped centres for axis labels (left to right) and which of them to draw: a label that would overlap the previous
    /// drawn one (closer than `gap`) is skipped.
    public static func fitLabels(centers: [CGFloat], widths: [CGFloat], plotWidth: CGFloat, gap: CGFloat = 4) -> [PlacedLabel] {
        var out: [PlacedLabel] = []
        var lastRight = -CGFloat.infinity
        for i in centers.indices where i < widths.count {
            let x = clampCenter(centers[i], width: widths[i], plotWidth: plotWidth)
            guard x - widths[i] / 2 >= lastRight + gap else { continue }
            out.append(PlacedLabel(index: i, x: x))
            lastRight = x + widths[i] / 2
        }
        return out
    }

    /// Centre of the value callout for the point at (`x`, `y`): above the point by `gap`, or below it when there is no room
    /// above; x clamped so it never clips at either edge.
    public static func calloutCenter(point: CGPoint, size: CGSize, plot: CGSize, gap: CGFloat = 9) -> CGPoint {
        let x = clampCenter(point.x, width: size.width, plotWidth: plot.width)
        let above = point.y - gap - size.height / 2
        let y = above - size.height / 2 >= 0 ? above : min(point.y + gap + size.height / 2, plot.height - size.height / 2)
        return CGPoint(x: x, y: y)
    }

    /// Compact dollar label for the sparkline's top gridline: "$0", "$8", "$12", "$1.5", "$0.40", "$1.2k".
    public static func moneyTick(_ v: Double) -> String {
        guard v.isFinite, v > 0 else { return "$0" }
        // Every threshold is checked after rounding to the digits shown, so 999.6 is "$1k" (not "$1000"), 9.95 is "$10"
        // (not "$9.9") and 0.999 is "$1" (not "$1.00").
        if v >= 10 {
            let whole = v.rounded()
            return whole >= 1000 ? "$" + trim(String(format: "%.1f", v / 1000)) + "k" : "$\(Int(whole))"
        }
        if v < 1 {
            let cent = (v * 100).rounded() / 100
            return cent >= 1 ? "$1" : String(format: "$%.2f", cent)
        }
        let tenth = (v * 10).rounded() / 10
        return tenth >= 10 ? "$10" : "$" + trim(String(format: "%.1f", tenth))
    }

    private static func trim(_ s: String) -> String { s.hasSuffix(".0") ? String(s.dropLast(2)) : s }
}

// MARK: Settings (pure)

public enum SettingsLogic {
    public static let budgetRange: ClosedRange<Double> = 1...500
    public static let budgetStep: Double = 1

    /// One +/- step of the daily budget, snapped to whole dollars and clamped to the range.
    public static func stepBudget(_ v: Double, up: Bool, range: ClosedRange<Double> = budgetRange, step: Double = budgetStep) -> Double {
        let base = v.isFinite ? v : range.lowerBound
        let snapped = up ? (base / step).rounded(.down) * step + step : (base / step).rounded(.up) * step - step
        return min(range.upperBound, max(range.lowerBound, snapped))
    }

    public static func canStep(_ v: Double, up: Bool, range: ClosedRange<Double> = budgetRange) -> Bool {
        up ? v < range.upperBound : v > range.lowerBound
    }

    /// Keyboard ids of the Settings controls, in layout order (top to bottom).
    public static let controlIDs = [
        "settings.budget", "settings.budget.minus", "settings.budget.plus",
        "settings.menubar", "settings.animate", "settings.login",
        "settings.folder.choose", "settings.folder.reset",
    ]
}
