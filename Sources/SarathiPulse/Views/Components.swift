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
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 11)).foregroundStyle(tint).frame(width: 14).accessibilityHidden(true)
            Text(title).font(Theme.row).foregroundStyle(titleColor).lineLimit(1)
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
    @Environment(PanelUIState.self) private var ui
    private var trim = State(initialValue: 0.0)
    private var areaOn = State(initialValue: false)
    private var dot = State(initialValue: 0.0)

    var body: some View {
        let final = preview || reduce
        GeometryReader { g in
            let pts = Self.points(values, in: g.size)
            ZStack(alignment: .topLeading) {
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
        .frame(height: 28)
        .padding(.horizontal, 4)
        .tip("\(tipLabel) \(values.reduce(0, +).formatted(.currency(code: "USD")))")
        .onChange(of: ui.entranceToken, initial: true) { _, _ in play() }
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

/// Current plan window: used % (line, fixed 0...100 scale) against an even pace (dotted diagonal) and a dot at now, under a
/// caption row ("This week" on the left, a "pace" legend on the right). No warning line (the bars above already turn amber
/// at the warn level) and no reset label (the bar row already says when it resets). Callers hide it below 2 samples.
/// Redraws only when its inputs change (at most every few minutes); no timeline, no per-second work.
struct PlanLineChart: View {
    let points: [PlanPoint]
    let domain: ClosedRange<Date>
    let window: PlanWindow
    let pace: Double
    nonisolated static let plotHeight: CGFloat = 64
    @Environment(\.isPreview) private var preview
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(PanelUIState.self) private var ui
    private var trim = State(initialValue: 0.0)
    private var areaOn = State(initialValue: false)
    private var dot = State(initialValue: 0.0)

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
        }
        .tip(PlanText.chartTip(window, pace: pace) + ". " + PlanText.chartTooltip)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PlanText.chartTip(window, pace: pace))
        .onChange(of: ui.entranceToken, initial: true) { _, _ in play() }
    }

    private static var paceStyle: Color { Theme.textTertiary.opacity(0.7) }
    /// Round dots (zero-length dashes with round caps), so "pace" reads as dotted, not dashed.
    private static var paceStroke: StrokeStyle { StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [0.01, 3.5]) }

    private func plot(final: Bool) -> some View {
        GeometryReader { g in
            let pts = Self.project(points, domain: domain, in: g.size)
            ZStack(alignment: .topLeading) {
                // 0% baseline grounds the 0...100 plot without gridlines.
                Path { p in let y = Self.y(0, in: g.size); p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: g.size.width, y: y)) }
                    .stroke(Theme.hairline, lineWidth: 1)
                Path { p in p.move(to: CGPoint(x: 0, y: Self.y(0, in: g.size))); p.addLine(to: CGPoint(x: g.size.width, y: Self.y(100, in: g.size))) }
                    .stroke(Self.paceStyle, style: Self.paceStroke)
                if pts.count >= 2 {
                    Path { p in
                        p.addPath(Sparkline.smooth(pts))
                        p.addLine(to: CGPoint(x: pts[pts.count - 1].x, y: g.size.height)); p.addLine(to: CGPoint(x: pts[0].x, y: g.size.height)); p.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [Theme.accentStart.opacity(0.18), Theme.accentStart.opacity(0)], startPoint: .top, endPoint: .bottom))
                    .opacity(final || areaOn.wrappedValue ? 1 : 0)
                    Sparkline.smooth(pts)
                        .trim(from: 0, to: final ? 1 : trim.wrappedValue)
                        .stroke(Theme.accentGradient, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                }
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
        .frame(height: Self.plotHeight)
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
