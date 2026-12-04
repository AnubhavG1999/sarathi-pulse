import SwiftUI
import PulseCore

private struct MiddleHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
/// Header + footer heights (padding included), summed.
private struct ChromeHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value += nextValue() }
}

private extension View {
    func measure<K: PreferenceKey>(_ key: K.Type) -> some View where K.Value == CGFloat {
        background(GeometryReader { Color.clear.preference(key: key, value: $0.size.height) })
    }
}

struct PanelView: View {
    @Environment(PulseModel.self) private var model
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    // `@State` is a macro whose plugin is absent on a CommandLineTools-only toolchain; use the wrapper type directly.
    private var middleState = State<CGFloat>(initialValue: 300)
    private var chromeState = State<CGFloat>(initialValue: 100)
    var preview = false

    init(preview: Bool = false) { self.preview = preview }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.panel, style: .continuous)
        let ui = model.ui
        Group {
            if !preview && !ui.panelOpen {
                Color.clear.frame(height: 1)     // closed: no tree, no subscriptions to snapshot data
            } else if preview {
                // Offscreen render: the whole panel at its natural height (the stage grows to fit; nothing scrolls).
                VStack(spacing: 0) { header; middle; footer }
            } else {
                // Header and footer stay pinned; only the middle scrolls, and the total never exceeds `ui.maxHeight`
                // (the preferred cap, already clamped to the screen's visible frame by the status controller).
                let mid = PanelSizing.middleHeight(content: middleState.wrappedValue, chrome: chromeState.wrappedValue, maxHeight: ui.maxHeight)
                VStack(spacing: 0) {
                    header.measure(ChromeHeightKey.self)
                    ScrollView(.vertical, showsIndicators: false) { middle.measure(MiddleHeightKey.self) }
                        .frame(height: mid)
                    footer.measure(ChromeHeightKey.self)
                }
                .onPreferenceChange(MiddleHeightKey.self) { middleState.wrappedValue = $0; reportHeight() }
                .onPreferenceChange(ChromeHeightKey.self) { chromeState.wrappedValue = $0; reportHeight() }
            }
        }
        .frame(width: PanelSizing.width)
        .background {
            // Live: the panel's NSGlassEffectView is the only surface. Preview: a flat translucent stand-in.
            if reduceTransparency { shape.fill(Color(nsColor: .windowBackgroundColor)) }
            else if preview { shape.fill(Theme.previewGlass) }
        }
        .clipShape(shape)
        .overlay {
            // 1 px hairline: top highlight fading to a faint bottom edge. No coloured ring.
            if contrast == .increased {
                shape.strokeBorder(Color.primary.opacity(0.55), lineWidth: StatusAccessibility.hairlineWidth(scale: scale, increasedContrast: true)).allowsHitTesting(false)
            } else {
                shape.strokeBorder(LinearGradient(colors: [Theme.innerTop, Theme.innerBottom], startPoint: .top, endPoint: .bottom), lineWidth: StatusAccessibility.hairlineWidth(scale: scale, increasedContrast: false))
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) { toast.padding(.bottom, 52).padding(.horizontal, 14) }
        .environment(\.isPreview, preview)
        .environment(ui)
        .environment(\.forceSurface, ForceSurface(hover: model.flags.forceHover, pressed: model.flags.forcePressed, focus: model.flags.forceFocus))
        .modifier(KeyCommands(enabled: !preview))
    }

    @ViewBuilder private var toast: some View {
        let ui = model.ui
        if ui.toastVisible {
            Label(ui.toastText, systemImage: ui.toastText == "Copied" ? "checkmark" : "exclamationmark.triangle").font(.system(size: 11, weight: .semibold)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hoverStroke, lineWidth: 1))
                .allowsHitTesting(false)
                .transition(ToastTransition.make(reduce: reduceMotion))
        }
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func reportHeight() {
        let ui = model.ui
        let chrome = chromeState.wrappedValue
        ui.contentHeightChanged?(chrome + PanelSizing.middleHeight(content: middleState.wrappedValue, chrome: chrome, maxHeight: ui.maxHeight))
    }

    private var header: some View {
        HeaderView().entrance(0).padding(.top, 12).padding(.bottom, 10)
    }

    private var footer: some View {
        VStack(spacing: 10) {
            Hairline()
            FooterView().entrance(6)
        }
        .padding(.top, 10).padding(.bottom, 12)
    }

    private var middle: some View {
        let snap = model.snapshot
        let ui = model.ui
        return VStack(spacing: 10) {
            if !model.homeValid {
                NotFoundCard().padding(.horizontal, 14).entrance(1)
            } else if let snap {
                RightNowCard(rn: snap.derived.rightNow)
                    .padding(.horizontal, 14).entrance(1)
                HelpersSection(snap: snap).entrance(2)
                ComingUpSection(snap: snap).entrance(3)
                if snap.hermesFound {
                    Hairline()
                    HealthSection(snap: snap).entrance(4)
                    if case .ok = snap.db {
                        Hairline()
                        switch snap.billingDisplay {
                        case .dollars: SpendSection(snap: snap).entrance(5)
                        case .plan(let p): PlanSection(snap: snap, plan: p).entrance(5)
                        case .apiKey(let f):
                            SpendSection(snap: snap, apiOnly: true).entrance(5)
                            if let f, let b = snap.billing {
                                Hairline()
                                PlanSection(snap: snap, plan: BillingDeriver.planView(b, now: model.now(snap.generatedAt)), fallback: f).entrance(5)
                            }
                        }
                    }
                    else { Hairline(); NoteLine("No session data").padding(.horizontal, 14) }
                }
            } else {
                NoteLine("Loading…").padding(.horizontal, 14)
            }
        }
        .animation(Motion.pick(reduceMotion, Motion.fade), value: ui.toastVisible)
    }
}

enum ToastTransition {
    static func make(reduce: Bool) -> AnyTransition {
        reduce ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(y: 6)).combined(with: .scale(scale: 0.96)), removal: .opacity)
    }
}

/// Panel-level keys: R refresh, Esc (cancel confirm / close drawer / close panel), ⌘C copy focused value, ⌘, settings, ⌘Q quit.
/// Text fields consume keys first, so typing in the URL field is unaffected. Never bound to restart.
struct KeyCommands: ViewModifier {
    let enabled: Bool
    @Environment(PulseModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var focus = FocusState<Bool>()

    init(enabled: Bool) { self.enabled = enabled }
    func body(content: Content) -> some View {
        if enabled {
            content.focusable().focusEffectDisabled()
                .focused(focus.projectedValue)
                .onKeyPress(phases: .down) { press in handle(press) }
                .onChange(of: model.ui.panelOpen, initial: true) { _, open in if open { focus.wrappedValue = true } }
        } else { content }
    }

    private func handle(_ p: KeyPress) -> KeyPress.Result {
        let ui = model.ui
        if p.key == .escape {
            if model.restart.phase == .confirming { model.restart.cancelConfirm(); return .handled }
            if ui.drawer.open != nil { withAnimation(Motion.layout) { ui.drawer.close() }; return .handled }
            ui.closePanel?()
            return .handled
        }
        if p.key == .tab { ui.keyTab(reverse: p.modifiers.contains(.shift)); return .handled }
        if p.modifiers.isEmpty {
            if p.key == .downArrow || p.key == .rightArrow { ui.keyArrow(forward: true); return .handled }
            if p.key == .upArrow || p.key == .leftArrow { ui.keyArrow(forward: false); return .handled }
            if (p.key == .return || p.key == .space), ui.activateFocused() { return .handled }
        }
        let cmd = p.modifiers.contains(.command)
        if !cmd, p.modifiers.isEmpty, p.characters == "r" || p.characters == "R" {
            ui.refreshToken += 1
            Task { await model.refresh() }
            return .handled
        }
        guard cmd else { return .ignored }
        switch p.characters {
        case ",": withAnimation(Motion.pick(reduce, Motion.layout)) { ui.settingsOpen.toggle() }; return .handled
        case "q": NSApp.terminate(nil); return .handled
        default: return .ignored
        }
    }
}

struct NoteLine: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(text).font(.system(size: 11)).foregroundStyle(Theme.textTertiary).frame(maxWidth: .infinity, alignment: .leading) }
}

// MARK: Header

struct HeaderView: View {
    @Environment(PulseModel.self) private var model
    @Environment(PanelUIState.self) private var ui
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var spin = State(initialValue: 0.0)
    private var glyph = State(initialValue: false)

    init() {}

    var body: some View {
        let snap = model.snapshot
        let state = snap?.hermesFound == false ? PulseState.idle : model.displayState
        let notFound = snap?.hermesFound == false
        let color = notFound ? Theme.idle : Theme.color(state)
        let today = snap?.spend.today ?? 0
        let sp = model.spendPresentation
        let costColor: Color = sp.level == .red ? Theme.problem : (sp.level == .amber ? Theme.warn : .primary)
        HStack(spacing: 10) {
            StatusGlow(color: color, active: state.isActive && !notFound)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    ZStack(alignment: .leading) {
                        Text(state.word).font(Theme.statusWord)
                            .id(state)
                            .transition(reduce ? .opacity : .opacity.combined(with: .offset(y: 4)))
                    }
                    .animation(reduce ? .easeInOut(duration: 0.2) : .easeInOut(duration: 0.25), value: state)
                    if glyph.wrappedValue {
                        Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.textTertiary)
                            .accessibilityHidden(true)
                            .rotationEffect(.degrees(spin.wrappedValue))
                            .transition(.opacity)
                    }
                }
                Text(notFound ? (snap?.derived.subtitle ?? "") : (snap?.model ?? "No model yet")).font(Theme.model).foregroundStyle(Theme.textSecondary).lineLimit(1)
                    .tip("Model used by the latest session")
            }
            Spacer()
            if let snap, snap.hermesFound, case .ok = snap.db {
                switch snap.billingDisplay {
                case .plan(let p):
                    if let b = p.binding {
                        (Text(PlanText.menuBar(b)).font(Theme.cost).foregroundStyle(b.usedPercent >= BillingDeriver.planWarn ? Theme.warn : .primary)
                         + Text(PlanText.headerSuffix(b)).font(.system(size: 11)).foregroundStyle(Theme.textTertiary))
                            .monospacedDigit().numericFlow(b.usedPercent)
                            .tip(PlanText.headerTooltip(b, now: model.now(snap.generatedAt)))
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel(PlanText.headerAccessibility(b))
                    } else {
                        Text("Plan").font(Theme.cost).foregroundStyle(Theme.textSecondary).tip(PlanText.notReported)
                    }
                case .apiKey:
                    (Text(sp.amount).font(Theme.cost).foregroundStyle(costColor) + Text(sp.budgetSuffix ?? "").font(.system(size: 11)).foregroundStyle(Theme.textTertiary))
                        .monospacedDigit().numericFlow(snap.spend.apiToday)
                        .tip(model.prefs.showDailyBudget ? "API key spend today vs daily budget" : "API key spend today")
                case .dollars:
                    (Text(sp.amount).font(Theme.cost).foregroundStyle(costColor) + Text(sp.budgetSuffix ?? "").font(.system(size: 11)).foregroundStyle(Theme.textTertiary))
                        .monospacedDigit().numericFlow(today)
                        .tip(model.prefs.showDailyBudget ? "Today's spend vs daily budget" : "Today's spend")
                }
            }
        }
        .padding(.horizontal, 14)
        .animation(.easeInOut(duration: 0.4), value: state)
        .onChange(of: ui.refreshToken) { _, _ in playRefresh() }
    }

    private func playRefresh() {
        withAnimation(.easeOut(duration: 0.1)) { glyph.wrappedValue = true }
        if !reduce { spin.wrappedValue = 0; withAnimation(.easeInOut(duration: 0.5)) { spin.wrappedValue = 360 } }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(reduce ? 150 : 550))
            withAnimation(.easeOut(duration: 0.15)) { glyph.wrappedValue = false }
        }
    }
}

struct StatusGlow: View {
    let color: Color
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(PanelUIState.self) private var ui
    private var phaseState = State(initialValue: false)

    init(color: Color, active: Bool) { self.color = color; self.active = active }
    private var phase: Bool { phaseState.wrappedValue }
    /// Breathing runs only while active AND the panel is open.
    private var animating: Bool { active && ui.panelOpen && !reduceMotion }
    var body: some View {
        ZStack {
            // Static radial glow: no .blur and no forever-animation (a looping blur re-rasterised on the CPU every
            // frame and kept re-evaluating cursor regions; measured as the main CPU cost while the panel was open).
            Circle().fill(RadialGradient(colors: [color.opacity(0.55), color.opacity(0)], center: .center, startRadius: 0, endRadius: 11))
                .frame(width: 22, height: 22)
                .opacity(active ? 0.9 : 0.5)
            Circle().fill(color).frame(width: 8, height: 8)
        }
        .frame(width: 22, height: 22)
        .accessibilityHidden(true)
        .onAppear { updateAnimation() }
        .onChange(of: animating) { updateAnimation() }
    }
    private func updateAnimation() {
        // Breathing removed (CPU): keep the hook so callers and tests stay unchanged.
        var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { phaseState.wrappedValue = false }
    }
}

// MARK: Right now

struct RightNowCard: View {
    let rn: RightNow
    @Environment(PulseModel.self) private var model
    @Environment(PanelUIState.self) private var ui
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var sheen = State(initialValue: false)

    init(rn: RightNow) { self.rn = rn }

    private var since: Date? { (rn.kind == .session || rn.kind == .helpers) ? model.liveTracker.liveSince(rn.liveIDs) : rn.since }

    var body: some View {
        let open = ui.drawer.open == "rightNow" && rn.kind != .idle
        let card = cardBody(open: open)
        if rn.kind == .idle {
            card.accessibilityElement(children: .combine).accessibilityLabel("Right now, \(rn.title)")
        } else {
            PulseButton(kind: .card, id: "rightNow", help: "Show details", a11y: "Right now, \(rn.title)",
                        a11yValue: [rn.detail, open ? "expanded" : "collapsed"].compactMap { $0 }.joined(separator: ", "), a11yHint: "Shows details",
                        action: { withAnimation(Motion.pick(reduceMotion, Motion.layout)) { ui.toggleDrawer("rightNow") } }) { card }
        }
    }

    private func cardBody(open: Bool) -> some View {
        let now = model.now(model.snapshot?.generatedAt ?? Date())
        let shape = RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(rn.title).font(Theme.rnTitle).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if rn.extraSessions > 0 {
                    Text("+\(rn.extraSessions) more").font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.textSecondary)
                        .lineLimit(1).fixedSize().padding(.horizontal, 6).padding(.vertical, 1.5).background(Capsule().fill(Theme.hairline))
                }
                if let since { LiveElapsed(since: since).fixedSize() }
                if rn.kind != .idle {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.textTertiary).accessibilityHidden(true)
                        .rotationEffect(.degrees(open && !reduceMotion ? 90 : 0))
                        .animation(reduceMotion ? nil : Motion.layout, value: open)
                }
            }
            if let s = rn.secondary { Text(s).font(.system(size: 10.5)).foregroundStyle(Theme.textTertiary).lineLimit(1) }
            if let d = rn.detail { Text(d).font(Theme.rnDetail).foregroundStyle(Theme.textSecondary).lineLimit(2).multilineTextAlignment(.leading) }
            if let p = rn.progress { progressBar(p) }
            if rn.stepText != nil || rn.eta != nil {
                Text([rn.stepText, rn.eta.map { "eta \($0)" }].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.textTertiary)
            }
            if open {
                Drawer {
                    if let s = since {
                        DrawerRow(key: "Elapsed") { LiveElapsed(since: s, font: Theme.drawerText) }
                        DrawerRow(key: "Started") { Text(Fmt.started(s, now: now)) }
                    }
                    if let st = rn.stepRaw { DrawerRow(key: "Step") { Text(st) } }
                    if let e = rn.eta { DrawerRow(key: "ETA") { Text(e) } }
                    if rn.kind != .idle { DrawerRow(key: "Source") { Text(rn.kind.sourceLabel) } }
                    if let a = rn.activity { DrawerRow(key: "Activity") { Text(a) } }
                    if let u = rn.updatedAt { DrawerRow(key: "Updated") { Text(Fmt.past(u, now: now)).opacity(rn.dimmed ? 0.6 : 1) } }
                }
                .transition(drawerTransition(reduceMotion))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.cardFill, in: shape)
        .overlay(shape.strokeBorder(LinearGradient(colors: [Theme.innerTop.opacity(0.45), Theme.innerBottom], startPoint: .top, endPoint: .bottom), lineWidth: 1))
        .opacity(rn.dimmed ? 0.55 : 1)
    }

    private func progressBar(_ p: Double) -> some View {
        GeometryReader { g in
            let w = max(3, g.size.width * p)
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.hairline)
                Capsule().fill(Theme.accentGradient).frame(width: w)
                    .overlay(alignment: .leading) {
                        if ui.panelOpen, !reduceMotion, rn.kind != .idle, !rn.dimmed {
                            Capsule().fill(Color.white.opacity(0.25)).frame(width: w * 0.25)
                                .offset(x: sheen.wrappedValue ? w * 0.75 : 0)
                                .onAppear { startSheen() }
                        }
                    }
                    .clipShape(Capsule())
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.4), value: p)
            }
        }
        .frame(height: 3)
    }

    private func startSheen() {
        sheen.wrappedValue = false
        withAnimation(.linear(duration: 1.4)) { sheen.wrappedValue = true }   // one sweep, not a loop (CPU)
    }
}

// MARK: Hermes not found

struct NotFoundCard: View {
    @Environment(PulseModel.self) private var model
    @Environment(PanelUIState.self) private var ui
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            Text(AboutInfo.notFoundTitle).font(Theme.rnTitle).accessibilityAddTraits(.isHeader)
            Text(AboutInfo.notFoundBody).font(Theme.rnDetail).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 4) {
                PulseButton(kind: .pill, id: "notfound.choose", help: "Choose Hermes folder…", a11y: "Choose Hermes folder", action: { HermesFolderPicker.choose(model: model, ui: ui) }) {
                    Label("Choose Hermes folder…", systemImage: "folder").font(.system(size: 11)).padding(.horizontal, 6).padding(.vertical, 3)
                }
                PulseButton(kind: .pill, id: "notfound.about", help: "Open the Hermes Agent website", a11y: "About Hermes Agent", a11yHint: "Opens the website in your browser", action: HermesFolderPicker.openHermesSite) {
                    Label("About Hermes Agent", systemImage: "arrow.up.right").font(.system(size: 11)).padding(.horizontal, 6).padding(.vertical, 3)
                }
            }
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, -6)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.cardFill, in: shape)
        .overlay(shape.strokeBorder(LinearGradient(colors: [Theme.innerTop.opacity(0.45), Theme.innerBottom], startPoint: .top, endPoint: .bottom), lineWidth: 1))
    }
}

@MainActor
enum HermesFolderPicker {
    static func openHermesSite() { if let u = URL(string: AboutInfo.hermesURL) { NSWorkspace.shared.open(u) } }

    /// NSOpenPanel (directories only). Closes the panel first; a folder without state.db is refused with a short alert.
    static func choose(model: PulseModel, ui: PanelUIState) {
        ui.closePanel?()
        NSApp.activate(ignoringOtherApps: true)
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = false; p.canCreateDirectories = false
        p.message = "Choose your Hermes folder (it contains state.db)"
        p.prompt = "Choose"
        guard p.runModal() == .OK, let url = p.url else { return }
        guard HermesHomeResolver.defaultIsValid(url.path) else {
            let a = NSAlert()
            a.messageText = "That folder has no state.db"
            a.informativeText = "Choose the Hermes Agent folder that contains state.db."
            a.runModal()
            return
        }
        Task { await model.setHermesFolder(url.path) }
    }
}
