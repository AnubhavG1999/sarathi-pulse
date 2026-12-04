import SwiftUI
import AppKit
import PulseCore

private struct PreviewKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { var isPreview: Bool { get { self[PreviewKey.self] } set { self[PreviewKey.self] = newValue } } }

func rowTransition(_ reduce: Bool) -> AnyTransition {
    reduce ? .opacity : .opacity.combined(with: .move(edge: .top)).combined(with: .scale(scale: 0.98, anchor: .top))
}

// MARK: Section header + collapsible section

struct SectionHeader<Trailing: View>: View {
    let title: String
    let collapsed: Bool
    @ViewBuilder var trailing: Trailing
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(Theme.sectionHeader).foregroundStyle(Color.secondary).lineLimit(1)
            Spacer(minLength: 6)
            if collapsed { trailing.font(Theme.rowValue).foregroundStyle(Theme.textSecondary) }
            Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.textTertiary)
                .rotationEffect(.degrees(collapsed || reduce ? 0 : 90))
                .animation(reduce ? nil : Motion.layout, value: collapsed)
                .accessibilityHidden(true)
        }
        .frame(height: 20)
        .contentShape(Rectangle())
    }
}

/// Header button + body that collapses (state persisted in `Prefs`). Collapsed headers keep a one-glance summary.
struct CollapsibleSection<Summary: View, Content: View>: View {
    let id: String
    let title: String
    var expandedTitle: String?
    @ViewBuilder var summary: Summary
    @ViewBuilder var content: Content
    @Environment(PulseModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        let collapsed = model.prefs.collapse.isCollapsed(id)
        VStack(alignment: .leading, spacing: 2) {
            PulseButton(kind: .row, id: "section.\(id)", help: collapsed ? "Expand" : "Collapse", isHeader: true, action: toggle) {
                SectionHeader(title: collapsed ? title : (expandedTitle ?? title), collapsed: collapsed) { summary }
            }
            .accessibilityLabel("\(title), \(collapsed ? "collapsed" : "expanded")")
            if !collapsed {
                VStack(alignment: .leading, spacing: 2) { content }
                    .padding(.horizontal, 8).clipped().padding(.horizontal, -8)   // clip slides, keep hover bleed
                    .transition(reduce ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(Motion.pick(reduce, Motion.layout), value: collapsed)
    }

    private func toggle() {
        withAnimation(Motion.pick(reduce, Motion.layout)) { model.prefs.collapse.toggle(id) }
    }
}

struct Row<Trailing: View>: View {
    let icon: String
    var tint: Color = Theme.textSecondary
    let title: String
    var titleColor: Color = .primary
    /// Long titles (Settings) may shrink slightly instead of truncating.
    var minScale: CGFloat = 1
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 11)).foregroundStyle(tint).frame(width: 14).accessibilityHidden(true)
            Text(title).font(Theme.row).foregroundStyle(titleColor).lineLimit(1).minimumScaleFactor(minScale)
            Spacer(minLength: 6)
            trailing.font(Theme.rowValue).foregroundStyle(Theme.textSecondary).lineLimit(1)
        }
        .frame(height: 24)
    }
}

struct Hairline: View {
    @Environment(\.displayScale) private var scale
    var body: some View { Rectangle().fill(Theme.hairline).frame(height: 1 / scale).padding(.horizontal, 14).accessibilityHidden(true) }
}

/// Elapsed time text; ticks every second only while the panel is open, static otherwise.
struct LiveElapsed: View {
    let since: Date
    var font: Font = Theme.rowValue
    @Environment(PulseModel.self) private var model
    var body: some View {
        if model.panelVisible && !FX.noTick {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in text(model.now(ctx.date)) }
        } else {
            text(model.now(Date()))
        }
    }
    private func text(_ now: Date) -> some View {
        let s = now.timeIntervalSince(since)
        return ElapsedText(seconds: s, font: font, color: Theme.textSecondary)
    }
}

/// Elapsed time as two pieces: the minute/hour part rolls (changes at most once a minute), the seconds part is
/// an `OdometerText` (Core Animation, render-server roll) instead of a SwiftUI animation.
struct ElapsedText: View {
    let seconds: TimeInterval
    var font: Font? = nil
    var color: Color = Theme.textSecondary
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(PanelUIState.self) private var ui
    // ImageRenderer (preview) cannot draw NSViewRepresentable (it shows a placeholder), so previews use plain Text.
    @Environment(\.isPreview) private var preview
    private static let spaceAdvance: CGFloat = (" " as NSString).size(withAttributes: [.font: OdometerText.font(11.5)]).width
    var body: some View {
        let p = Fmt.elapsedParts(seconds)
        let r = OdometerLogic.splitGap(p.rolling)
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            if !r.text.isEmpty { RollingText(text: r.text, font: font).foregroundStyle(color) }
            if r.gap && !p.seconds.isEmpty { Color.clear.frame(width: Self.spaceAdvance, height: 1) }
            if !p.seconds.isEmpty {
                if FX.noOdometer || preview {
                    Text(p.seconds).font(font).monospacedDigit().foregroundStyle(color).lineLimit(1).fixedSize()
                        .contentTransition(.identity)
                        .transaction { t in
                            t.animation = nil
                            t.disablesAnimations = true
                        }
                } else {
                    OdometerText(text: p.seconds, color: color, animate: ui.panelOpen && !reduce)
                        .alignmentGuide(.firstTextBaseline) { _ in OdometerText.ascender(11.5) }
                        .accessibilityHidden(true)
                }
            }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Fmt.elapsed(seconds))
    }
}

// MARK: Sparkline

struct SparkShape: Shape {
    let values: [Double]
    var area = false
    func path(in rect: CGRect) -> Path {
        let pts = Sparkline.points(values, in: rect.size)
        var p = Sparkline.smooth(pts)
        if area, !pts.isEmpty {
            p.addLine(to: CGPoint(x: rect.width, y: rect.height)); p.addLine(to: CGPoint(x: 0, y: rect.height)); p.closeSubpath()
        }
        return p
    }
}

/// Sparkline gridlines at 0, half and max (the same padded scale as `Sparkline.points`).
struct SparkGrid: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let pad = Sparkline.pad, h = rect.height - pad * 2
        for f in [0.0, 0.5, 1.0] {
            let y = pad + h * CGFloat(f)
            p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: rect.width, y: y))
        }
        return p
    }
}

struct BudgetLine: Shape {
    let values: [Double]
    let budget: Double?
    func path(in rect: CGRect) -> Path {
        let maxV = max(values.max() ?? 0, 0.01)
        guard let budget, budget <= 1.5 * maxV else { return Path() }
        let pad: CGFloat = 4, h = rect.height - pad * 2
        let y = pad + h * (1 - CGFloat(budget / maxV))
        var d = Path(); d.move(to: CGPoint(x: 0, y: y)); d.addLine(to: CGPoint(x: rect.width, y: y))
        return d
    }
}

struct Sparkline: View {
    let values: [Double]
    /// nil hides the budget line.
    let budget: Double?
    var tipLabel = "7-day spend"
    @Environment(\.isPreview) private var preview
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(PanelUIState.self) private var ui
    private var trim = State(initialValue: 0.0)
    private var areaOn = State(initialValue: false)
    private var dot = State(initialValue: 0.0)
    private var axisColor: Color { Theme.axisText(contrast) }

    init(values: [Double], budget: Double?, tipLabel: String = "7-day spend") {
        self.values = values; self.budget = budget; self.tipLabel = tipLabel
    }

    var body: some View {
        let final = preview || reduce
        let maxV = values.max() ?? 0
        HStack(spacing: 6) {
            plot(final: final)
            // Same y-axis treatment as the plan chart: faint gridlines at 0, half and max; the max and $0 in a right gutter.
            // With all zeros the top label would repeat "$0", and with fewer than 2 values there is no line to scale.
            ZStack(alignment: .topTrailing) {
                if values.count >= 2 {
                    if maxV > 0 { Text(ChartAxis.moneyTick(maxV)).position(x: Self.gutter / 2, y: Self.pad + 1) }
                    Text("$0").position(x: Self.gutter / 2, y: Self.height - Self.pad - 1)
                }
            }
            .font(Theme.axisLabel).foregroundStyle(axisColor).lineLimit(1).minimumScaleFactor(0.8)
            .frame(width: Self.gutter, height: Self.height)
            .accessibilityHidden(true)
        }
        .frame(height: Self.height)
        .padding(.horizontal, 4)
        .tip("\(tipLabel) \(values.reduce(0, +).formatted(.currency(code: "USD")))")
        .onChange(of: ui.entranceToken, initial: true) { _, _ in play() }
    }

    nonisolated static let height: CGFloat = 28
    nonisolated static let gutter: CGFloat = 24
    nonisolated static let pad: CGFloat = 4

    private func plot(final: Bool) -> some View {
        GeometryReader { g in
            let pts = Self.points(values, in: g.size)
            ZStack(alignment: .topLeading) {
                if values.count >= 2 { SparkGrid().stroke(Theme.gridline(contrast), lineWidth: 1) }
                BudgetLine(values: values, budget: budget).stroke(Theme.hairline, style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                SparkShape(values: values, area: true)
                    .fill(LinearGradient(colors: [Theme.accentStart.opacity(0.18), Theme.accentStart.opacity(0)], startPoint: .top, endPoint: .bottom))
                    .opacity(final || areaOn.wrappedValue ? 1 : 0)
                SparkShape(values: values)
                    .trim(from: 0, to: final ? 1 : trim.wrappedValue)
                    .stroke(Theme.accentGradient, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                if let last = pts.last {
                    ZStack {
                        Circle().fill(Theme.accentEnd.opacity(0.3)).frame(width: 12, height: 12)
                        Circle().fill(Theme.accentEnd).frame(width: 4, height: 4)
                    }
                    .scaleEffect(final ? 1 : dot.wrappedValue)
                    .position(x: last.x, y: last.y)
                }
            }
        }
    }

    /// Draw-in on panel entrance only (data updates don't replay).
    private func play() {
        guard !preview, !reduce else { return }
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { trim.wrappedValue = 0; areaOn.wrappedValue = false; dot.wrappedValue = 0 }
        Task { @MainActor in
            await Task.yield()
            withAnimation(.easeOut(duration: 0.6)) { trim.wrappedValue = 1 }
            withAnimation(.easeOut(duration: 0.4).delay(0.2)) { areaOn.wrappedValue = true }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.6).delay(0.55)) { dot.wrappedValue = 1 }
        }
    }

    nonisolated static func points(_ values: [Double], in size: CGSize) -> [CGPoint] {
        guard values.count > 1 else { return [] }
        let maxV = max(values.max() ?? 0, 0.01)
        let pad: CGFloat = 4
        let h = size.height - pad * 2
        return values.enumerated().map { CGPoint(x: size.width * CGFloat($0.offset) / CGFloat(values.count - 1), y: pad + h * (1 - CGFloat($0.element / maxV))) }
    }

    /// Catmull-Rom spline through the points.
    nonisolated static func smooth(_ p: [CGPoint]) -> Path {
        var path = Path()
        guard let first = p.first else { return path }
        path.move(to: first)
        for i in 0..<(p.count - 1) {
            let p0 = i > 0 ? p[i - 1] : p[i], p1 = p[i], p2 = p[i + 1], p3 = i + 2 < p.count ? p[i + 2] : p[i + 1]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
        return path
    }
}

// MARK: Plan line chart

/// Current plan window: used % (line, fixed 0...100 scale) against an even pace (dotted diagonal), under a caption row
/// ("This week" on the left, a "pace" legend on the right). A y axis (faint 25% gridlines, 0/50/100% labels in a right
/// gutter), an x axis (weekday labels for a week, hour ticks for a 5 hour session), a gradient line over a filled area,
/// and a "now" dot with a halo and a value callout ("42%", amber above pace or at the warn level). No warning line and no
/// reset label (the bar rows above already show both). Callers hide it below 2 samples.
/// Redraws only when its inputs change (at most once a minute); no timeline, no per-second work, no blur or shadow.
struct PlanLineChart: View {
    let points: [PlanPoint]
    let domain: ClosedRange<Date>
    let window: PlanWindow
    let pace: Double
    /// Clock floored to the minute (`PlanChart.paceClock`), only for the VoiceOver "resets ..." phrase.
    var now = Date()
    nonisolated static let plotHeight: CGFloat = 60
    /// Right gutter for the y labels, and the x label row under the plot.
    nonisolated static let gutter: CGFloat = 26
    nonisolated static let xAxisHeight: CGFloat = 14
    @Environment(\.displayScale) private var scale
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isPreview) private var preview
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(PanelUIState.self) private var ui
    private var trim = State(initialValue: 0.0)
    private var areaOn = State(initialValue: false)
    private var dot = State(initialValue: 0.0)

    init(points: [PlanPoint], domain: ClosedRange<Date>, window: PlanWindow, pace: Double, now: Date = Date()) {
        self.points = points; self.domain = domain; self.window = window; self.pace = pace; self.now = now
    }

    nonisolated static let pad: CGFloat = 4

    nonisolated static func project(_ pts: [PlanPoint], domain: ClosedRange<Date>, in size: CGSize) -> [CGPoint] {
        let span = max(1, domain.upperBound.timeIntervalSince(domain.lowerBound))
        let h = size.height - pad * 2
        return pts.map {
            CGPoint(x: size.width * CGFloat($0.t.timeIntervalSince(domain.lowerBound) / span), y: pad + h * (1 - CGFloat(min(100, max(0, $0.p)) / 100)))
        }
    }

    nonisolated static func y(_ p: Double, in size: CGSize) -> CGFloat { pad + (size.height - pad * 2) * (1 - CGFloat(p / 100)) }

    var body: some View {
        let final = preview || reduce
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Text(PlanText.chartCaption(window)).font(.system(size: 11)).foregroundStyle(Theme.textTertiary).lineLimit(1)
                Spacer(minLength: 6)
                Path { p in p.move(to: CGPoint(x: 0, y: 1)); p.addLine(to: CGPoint(x: 12, y: 1)) }
                    .stroke(Self.paceStyle, style: Self.paceStroke).frame(width: 12, height: 2)
                Text(PlanText.paceLegend).font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
            }
            plot(final: final).padding(.horizontal, 4)   // room for the dot's halo; the caption aligns with the rows above
                .accessibilityHidden(true)               // axis labels and callout are never read on their own
        }
        .tip(PlanText.chartTip(window, pace: pace) + ". " + PlanText.chartTooltip)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PlanText.chartAccessibility(window, pace: readingPace, status: status, now: now))
        .onChange(of: ui.entranceToken, initial: true) { _, _ in play() }
    }

    /// Pace at the latest reading's own time (falls back to `pace`, now, without points).
    private var readingPace: Double {
        guard let last = points.last else { return pace }
        return PlanChart.pace(at: last.t, domain: domain)
    }

    /// The latest reading against pace at that reading's own time (so the tint matches the dot's side of the diagonal).
    /// The VoiceOver label quotes the same pace, so "elapsed" and "above pace" never come from two different clocks.
    private var status: PaceStatus {
        guard let last = points.last else { return .on }
        return PaceStatus.of(used: last.p, pace: readingPace)
    }

    private static var paceStyle: Color { Theme.textTertiary.opacity(0.7) }
    /// Round dots (zero-length dashes with round caps), so "pace" reads as dotted, not dashed.
    private static var paceStroke: StrokeStyle { StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [0.01, 3.5]) }
    private static let calloutFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
    private static let axisFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular)
    private static func textWidth(_ s: String, _ f: NSFont) -> CGFloat { ceil((s as NSString).size(withAttributes: [.font: f]).width) }

    private func plot(final: Bool) -> some View {
        GeometryReader { g in
            let size = CGSize(width: max(1, g.size.width - Self.gutter), height: Self.plotHeight)
            let pts = Self.project(points, domain: domain, in: size)
            ZStack(alignment: .topLeading) {
                yAxis(size)
                xAxis(size)
                Path { p in p.move(to: CGPoint(x: 0, y: Self.y(0, in: size))); p.addLine(to: CGPoint(x: size.width, y: Self.y(100, in: size))) }
                    .stroke(Self.paceStyle, style: Self.paceStroke)
                if pts.count >= 2 {
                    let base = Self.y(0, in: size)
                    let top = pts.map(\.y).min() ?? 0
                    Path { p in
                        p.addPath(Sparkline.smooth(pts))
                        p.addLine(to: CGPoint(x: pts[pts.count - 1].x, y: base)); p.addLine(to: CGPoint(x: pts[0].x, y: base)); p.closeSubpath()
                    }
                    // Fuller area: strongest at the line's highest point, fading to nothing at the 0% baseline.
                    .fill(LinearGradient(stops: [.init(color: Theme.accentStart.opacity(0.30), location: 0),
                                                 .init(color: Theme.accentEnd.opacity(0.10), location: 0.6),
                                                 .init(color: Theme.accentEnd.opacity(0), location: 1)],
                                         startPoint: UnitPoint(x: 0.5, y: top / max(1, g.size.height)), endPoint: UnitPoint(x: 0.5, y: base / max(1, g.size.height))))
                    .opacity(final || areaOn.wrappedValue ? 1 : 0)
                    // Gradient along the line's length: faint at the window start, full accent at now.
                    Sparkline.smooth(pts)
                        .trim(from: 0, to: final ? 1 : trim.wrappedValue)
                        .stroke(LinearGradient(colors: [Theme.accentStart.opacity(0.45), Theme.accentStart, Theme.accentEnd],
                                               startPoint: UnitPoint(x: pts[0].x / max(1, g.size.width), y: 0.5),
                                               endPoint: UnitPoint(x: max(pts[0].x + 1, pts[pts.count - 1].x) / max(1, g.size.width), y: 0.5)),
                                style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
                }
                if let last = pts.last, let lp = points.last {
                    nowMarker(at: last, value: lp.p, plot: size, final: final)
                }
            }
        }
        .frame(height: Self.plotHeight + Self.xAxisHeight)
    }

    /// Faint gridlines every 25% (the 0% baseline a little stronger) and 0/50/100% labels in the right gutter.
    private func yAxis(_ size: CGSize) -> some View {
        let ticks = ChartAxis.percentTicks(plotHeight: size.height - Self.pad * 2)
        return ZStack(alignment: .topLeading) {
            Path { p in
                for t in ticks where t.fraction > 0 {
                    let y = Self.y(t.fraction * 100, in: size)
                    p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y))
                }
            }
            .stroke(Theme.gridline(contrast), lineWidth: 1 / max(1, scale))
            Path { p in let y = Self.y(0, in: size); p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y)) }
                .stroke(Theme.hairline, lineWidth: 1)
            ForEach(Array(ticks.enumerated()), id: \.offset) { _, t in
                if let l = t.label {
                    Text(l).font(Theme.axisLabel).foregroundStyle(Theme.axisText(contrast)).lineLimit(1).fixedSize()
                        .frame(width: Self.gutter - 4, alignment: .trailing)
                        .position(x: size.width + 2 + (Self.gutter - 4) / 2, y: min(max(Self.y(t.fraction * 100, in: size), 6), size.height - 2))
                }
            }
        }
    }

    /// Small ticks on the baseline at day (or hour) boundaries, labels under the plot.
    private func xAxis(_ size: CGSize) -> some View {
        let axis = ChartAxis.timeAxis(domain: domain)
        let texts = axis.labels.map { $0.label ?? "" }
        let fitted = ChartAxis.fitLabels(centers: axis.labels.map { CGFloat($0.fraction) * size.width },
                                         widths: texts.map { Self.textWidth($0, Self.axisFont) }, plotWidth: size.width)
        let base = Self.y(0, in: size)
        return ZStack(alignment: .topLeading) {
            Path { p in
                for f in axis.ticks {
                    let x = (CGFloat(f) * size.width).rounded() + 0.5
                    p.move(to: CGPoint(x: x, y: base)); p.addLine(to: CGPoint(x: x, y: base + 3))
                }
            }
            .stroke(Theme.hairline, lineWidth: 1)
            ForEach(fitted, id: \.index) { item in
                Text(texts[item.index]).font(Theme.axisLabel).foregroundStyle(Theme.axisText(contrast)).lineLimit(1).fixedSize()
                    .position(x: item.x, y: size.height + Self.xAxisHeight / 2 + 1)
            }
        }
    }

    /// Dot with a halo at the latest reading, and its value callout (never clipped; above the dot unless there is no room).
    private func nowMarker(at p: CGPoint, value: Double, plot: CGSize, final: Bool) -> some View {
        let warn = value >= BillingDeriver.planWarn
        let dotTint = warn ? Theme.warn : Theme.accentEnd
        let calloutTint = warn || status == .above ? Theme.warn : Theme.accentEnd
        let text = "\(Int(min(100, max(0, value)).rounded()))%"
        let csize = CGSize(width: Self.textWidth(text, Self.calloutFont) + 10, height: 15)
        let c = ChartAxis.calloutCenter(point: p, size: csize, plot: plot)
        let shown = final ? 1 : dot.wrappedValue
        return ZStack(alignment: .topLeading) {
            ZStack {
                Circle().fill(dotTint.opacity(0.16)).frame(width: 16, height: 16)
                Circle().strokeBorder(dotTint.opacity(0.45), lineWidth: 1).frame(width: 10, height: 10)
                Circle().fill(dotTint).frame(width: 5, height: 5)
            }
            .scaleEffect(shown)
            .position(x: p.x, y: p.y)
            Text(text).font(Font(Self.calloutFont)).foregroundStyle(calloutTint).lineLimit(1).fixedSize()
                .frame(width: csize.width, height: csize.height)
                .background(Capsule().fill(calloutTint.opacity(0.14)))
                .overlay(Capsule().strokeBorder(calloutTint.opacity(0.30), lineWidth: 1))
                .opacity(min(1, max(0, shown)))
                .scaleEffect(min(1, max(0.6, shown)))
                .position(x: c.x, y: c.y)
        }
    }

    /// Draw-in on panel entrance only (data updates don't replay), like `Sparkline`.
    private func play() {
        guard !preview, !reduce else { return }
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { trim.wrappedValue = 0; areaOn.wrappedValue = false; dot.wrappedValue = 0 }
        Task { @MainActor in
            await Task.yield()
            withAnimation(.easeOut(duration: 0.6)) { trim.wrappedValue = 1 }
            withAnimation(.easeOut(duration: 0.4).delay(0.2)) { areaOn.wrappedValue = true }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.6).delay(0.55)) { dot.wrappedValue = 1 }
        }
    }
}

// MARK: Drawer

/// Hairline + two-column key/value grid shown inside a card or row.
struct Drawer<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Rectangle().fill(Theme.hairline).frame(height: 1)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) { content }
        }
        .padding(.top, 0)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct DrawerRow<Value: View>: View {
    let key: String
    @ViewBuilder var value: Value
    var body: some View {
        GridRow {
            Text(key).font(Theme.drawerText).foregroundStyle(Theme.textTertiary).gridColumnAlignment(.leading)
            value.font(Theme.drawerText).foregroundStyle(Theme.textSecondary).lineLimit(1)
        }
    }
}

func drawerTransition(_ reduce: Bool) -> AnyTransition { reduce ? .opacity : .opacity.combined(with: .move(edge: .top)) }
