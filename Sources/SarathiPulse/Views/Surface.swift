import SwiftUI
import AppKit
import PulseCore

// MARK: QA overrides

struct ForceSurface: Equatable {
    var hover: String?
    var pressed: String?
    var focus: String?
}
private struct ForceSurfaceKey: EnvironmentKey { static let defaultValue = ForceSurface() }
extension EnvironmentValues { var forceSurface: ForceSurface { get { self[ForceSurfaceKey.self] } set { self[ForceSurfaceKey.self] = newValue } } }

// MARK: Surface

enum SurfaceKind {
    case card, row, pill, icon
    var scale: CGFloat { switch self { case .card: 1.015; case .row: 1.0; case .pill: 1.03; case .icon: 1.08 } }
    var radius: CGFloat { switch self { case .card: Radius.card; case .row: Radius.row; default: Radius.pill } }
}

/// Hover / press / focus treatment. Hover state is local to each surface (never stored in a shared model).
/// Hover changes only fill, stroke and scale, never layout.
struct Surface: ViewModifier {
    let kind: SurfaceKind
    let id: String
    var clickable = true
    var pressed = false
    @Environment(\.forceSurface) private var force
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.isEnabled) private var enabled
    @Environment(PanelUIState.self) private var ui
    private var hoverState = State(initialValue: false)

    init(kind: SurfaceKind, id: String, clickable: Bool = true, pressed: Bool = false) {
        self.kind = kind; self.id = id; self.clickable = clickable; self.pressed = pressed
    }

    func body(content: Content) -> some View {
        let hover = (hoverState.wrappedValue || force.hover == id) && enabled
        let focused = ui.kb.focusedID == id
        let down = (pressed || force.pressed == id) && enabled
        let shape = RoundedRectangle(cornerRadius: kind.radius, style: .continuous)
        let bleed: CGFloat = kind == .row ? -6 : 0
        content
            .overlay { shape.fill(down ? Theme.pressedFill : Theme.hoverFill).opacity(hover || down ? 1 : 0).padding(.horizontal, bleed).allowsHitTesting(false) }
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [Theme.hoverStroke, Theme.hoverStroke.opacity(0.3)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
                    .opacity(hover ? 1 : 0).padding(.horizontal, bleed).allowsHitTesting(false)
            }
            .overlay { if (focused && enabled) || force.focus == id { shape.strokeBorder(Theme.focusRing, lineWidth: 2).padding(-2).padding(.horizontal, bleed).allowsHitTesting(false) } }
            .scaleEffect(down ? 0.97 : (hover && !reduce ? kind.scale : 1))
            .animation(down ? Motion.press : Motion.pick(reduce, Motion.lift), value: down)
            .animation(hover ? Motion.hoverIn : Motion.hoverOut, value: hover)
            .contentShape(shape)
            .hoverIf(!FX.noOnHover) { h in
                if FX.noHover { return }
                hoverState.wrappedValue = h
                if h { ui.mouseActivity() }
                // No NSCursor changes (native menu panels keep the arrow) and no continuous-hover tracking: both made
                // AppKit re-evaluate cursor regions every frame, and with an accessibility pointer each set is costly.
            }
            .onChange(of: pressed) { _, p in if p { ui.mouseActivity() } }
            .onChange(of: ui.panelOpen) { _, open in if !open { hoverState.wrappedValue = false } }
            .onDisappear { hoverState.wrappedValue = false }
    }
}

struct SurfaceButtonStyle: ButtonStyle {
    let kind: SurfaceKind
    let id: String
    func makeBody(configuration c: Configuration) -> some View {
        c.label.modifier(Surface(kind: kind, id: id, pressed: c.isPressed))
    }
}

extension View {
    /// Preview-only helper: applies the surface states to a label that ImageRenderer cannot draw as a Button.
    func surface(_ k: SurfaceKind, _ id: String, clickable: Bool = false) -> some View {
        modifier(Surface(kind: k, id: id, clickable: clickable))
    }
}

/// A borderless button with the shared surface treatment. In offscreen preview (ImageRenderer cannot draw AppKit
/// controls) it renders just the label, with the same visual states applied to the label.
struct PulseButton<Label: View>: View {
    @Environment(\.isPreview) private var preview
    var kind: SurfaceKind = .row
    var id: String = ""
    var help: String = ""
    var a11y: String?
    var a11yValue: String?
    var a11yHint: String?
    var isHeader = false
    /// false: never joins the keyboard focus order and is not focusable (mouse-only, e.g. restart).
    var keyboard = true
    let action: () -> Void
    @ViewBuilder var label: Label
    @Environment(\.isEnabled) private var enabled
    @Environment(PanelUIState.self) private var ui

    var body: some View {
        if preview {
            label.surface(kind, id)
        } else {
            Button(action: action) { label }
                .buttonStyle(SurfaceButtonStyle(kind: kind, id: id))
                .focusEffectDisabled()
                .tip(help)
                .accessibilityLabel(a11y ?? help)
                .accessibilityValue(a11yValue ?? "")
                .accessibilityHint(a11yHint ?? "")
                .accessibilityAddTraits(isHeader ? [.isHeader] : [])
                .focusable(keyboard)
                .onAppear { if keyboard { ui.register(id, enabled: enabled, action: action) } }
                .onChange(of: enabled) { _, now in if keyboard { ui.setEnabled(id, now) } }
                .onDisappear { if keyboard { ui.unregister(id) } }
        }
    }
}

// MARK: Entrance stagger

struct Entrance: ViewModifier {
    let index: Int
    @Environment(\.isPreview) private var preview
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(PanelUIState.self) private var ui
    private var shown = State(initialValue: false)

    init(index: Int) { self.index = index }

    func body(content: Content) -> some View {
        let on = shown.wrappedValue || preview
        content
            .opacity(on ? 1 : 0)
            .offset(y: on || reduce ? 0 : 6)
            .onChange(of: ui.entranceToken, initial: true) { _, _ in play() }
    }

    private func play() {
        guard !preview else { return }
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { shown.wrappedValue = false }
        let anim: Animation = reduce ? .easeOut(duration: 0.15) : .spring(response: 0.34, dampingFraction: 0.86).delay(0.035 * Double(min(index, 7)))
        Task { @MainActor in
            await Task.yield()
            withAnimation(anim) { shown.wrappedValue = true }
        }
    }
}
extension View { func entrance(_ i: Int) -> some View { modifier(Entrance(index: i)) } }

// MARK: Numeric text

struct NumericFlow: ViewModifier {
    let value: Double
    @Environment(\.accessibilityReduceMotion) private var reduce
    func body(content: Content) -> some View {
        if reduce { content.contentTransition(.identity) }
        else { content.contentTransition(.numericText(value: value)).animation(.snappy(duration: 0.3), value: value) }
    }
}
extension View { func numericFlow(_ v: Double) -> some View { modifier(NumericFlow(value: v)) } }

/// One Text value with a number roll. The transition and its short animation live on this Text only (never on a parent);
/// Reduce Motion renders plain text. Fixed size so a width change cannot push neighbours around.
struct RollingText: View {
    let text: String
    var countsDown = false
    var font: Font? = nil
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.rollingEnabled) private var enabled
    @Environment(PanelUIState.self) private var ui
    var body: some View {
        if enabled, RollingMode.current != .none, (!FX.noRoll) && RollPolicy.shouldRoll(openedAt: ui.openedAt, now: Date(), reduceMotion: reduce) {
            base.contentTransition(.numericText(countsDown: countsDown))
                .animation(.snappy(duration: 0.14), value: text)
        } else {
            base.contentTransition(.identity).transaction { $0.disablesAnimations = true }
        }
    }
    private var base: some View {
        Text(text).font(font).monospacedDigit().lineLimit(1).fixedSize().multilineTextAlignment(.trailing)
    }
}

private struct RollingEnabledKey: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues { var rollingEnabled: Bool { get { self[RollingEnabledKey.self] } set { self[RollingEnabledKey.self] = newValue } } }

/// Debug-only A/B switch `SARATHI_ROLL=none|all` (default all), read once at startup. Release builds always roll.
enum RollingMode {
    case all, none
    static let current: RollingMode = {
        #if DEBUG
        return ProcessInfo.processInfo.environment["SARATHI_ROLL"] == "none" ? .none : .all
        #else
        return .all
        #endif
    }()
}

// MARK: Shake

struct ShakeEffect: GeometryEffect {
    var shakes: CGFloat
    var animatableData: CGFloat { get { shakes } set { shakes = newValue } }
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 4 * sin(shakes * .pi * 2 * 3), y: 0))
    }
}

/// 11 pt spinner. Rotates only while the panel is visible; Reduce Motion shows a static arc.
struct ProgressRing: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.isPreview) private var preview
    @Environment(PanelUIState.self) private var ui
    private var angle = State(initialValue: 0.0)

    init() {}
    private var spinning: Bool { ui.panelOpen && !reduce && !preview }
    var body: some View {
        ZStack {
            Circle().stroke(Theme.warn.opacity(0.25), lineWidth: 1.5)
            Circle().trim(from: 0, to: 0.7).stroke(Theme.warn, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                .rotationEffect(.degrees(angle.wrappedValue))
        }
        .frame(width: 11, height: 11)
        .onAppear { update() }
        .onChange(of: spinning) { update() }
    }
    private func update() {
        if spinning {
            angle.wrappedValue = 0
            withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { angle.wrappedValue = 360 }
        } else {
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { angle.wrappedValue = 0 }
        }
    }
}
