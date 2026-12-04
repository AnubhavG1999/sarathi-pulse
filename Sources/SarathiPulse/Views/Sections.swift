import SwiftUI
import PulseCore

private struct HelperItem: Identifiable {
    let id: String
    let icon: String
    let title: String
    let elapsed: TimeInterval
    let started: Date?
    let source: String
    let activity: String?
}

private func absoluteTime(_ d: Date) -> String { d.formatted(date: .abbreviated, time: .shortened) }

// MARK: Helpers

struct HelpersSection: View {
    let snap: Snapshot
    @Environment(PulseModel.self) private var model
    @Environment(PanelUIState.self) private var ui
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func items(now: Date) -> [HelperItem] {
        var out: [HelperItem] = []
        for (si, s) in snap.liveSessions.enumerated() where s.isSubagent {
            var t = "Helper"
            var act: String?
            if case .tool(let n) = s.activity { t += " · \(n)"; act = n }
            out.append(HelperItem(id: "s-\(si)", icon: "person.2", title: t, elapsed: now.timeIntervalSince(s.startedAt), started: s.startedAt, source: "Helper session", activity: act))
        }
        for b in snap.builds {
            out.append(HelperItem(id: "b-\(b.id)", icon: "hammer", title: b.label, elapsed: b.elapsed, started: now.addingTimeInterval(-b.elapsed), source: "Claude Code", activity: nil))
        }
        for (i, p) in (snap.processes.value ?? []).enumerated() where !(p.name == "claude" && !snap.builds.isEmpty) {
            out.append(HelperItem(id: "p-\(i)-" + p.name, icon: "gearshape", title: p.name, elapsed: p.elapsed ?? 0,
                                  started: p.elapsed.map { now.addingTimeInterval(-$0) }, source: "Background process", activity: nil))
        }
        return out
    }

    var body: some View {
        let now = model.now(snap.generatedAt)
        let all = items(now: now)
        if !all.isEmpty {
            let shown = Array(all.prefix(6))
            CollapsibleSection(id: "helpers", title: "Helpers", expandedTitle: "Helpers · \(all.count)") {
                Text("\(all.count)")
            } content: {
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, it in
                    helperRow(it, index: i, now: now)
                        .transition(rowTransition(reduceMotion))
                }
                if all.count > 6 { NoteLine("+\(all.count - 6) more") }
            }
            .animation(Motion.pick(reduceMotion, Theme.rowSpring), value: shown.map(\.id))
            .padding(.horizontal, 14)
        }
    }

    private func helperRow(_ it: HelperItem, index: Int, now: Date) -> some View {
        let rid = "helpers.row.\(index)"
        let open = ui.drawer.open == rid
        return PulseButton(kind: .row, id: rid,
                           help: "Started \(it.started.map { Fmt.started($0, now: now) } ?? "unknown") · click for details",
                           action: { withAnimation(Motion.pick(reduceMotion, Motion.layout)) { ui.toggleDrawer(rid) } }) {
            VStack(alignment: .leading, spacing: 4) {
                Row(icon: it.icon, tint: Theme.accentStart, title: it.title) {
                    ElapsedText(seconds: it.elapsed)
                }
                if open {
                    Drawer {
                        if let s = it.started { DrawerRow(key: "Started") { Text(Fmt.started(s, now: now)) } }
                        DrawerRow(key: "Elapsed") { Text(Fmt.elapsed(it.elapsed)) }
                        DrawerRow(key: "Source") { Text(it.source) }
                        if let a = it.activity { DrawerRow(key: "Activity") { Text(a) } }
                    }
                    .padding(.leading, 22).padding(.bottom, 4)
                    .transition(drawerTransition(reduceMotion))
                }
            }
        }
    }
}

// MARK: Coming up

struct ComingUpSection: View {
    let snap: Snapshot
    @Environment(PulseModel.self) private var model
    @Environment(PanelUIState.self) private var ui
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let now = model.now(snap.generatedAt)
        switch snap.cron {
        case .ok(let c) where !c.comingUp.isEmpty:
            CollapsibleSection(id: "comingUp", title: "Coming up") {
                RollingText(text: c.comingUp.first?.nextRun.map { Fmt.future($0, now: now) } ?? "", countsDown: true)
            } content: {
                ForEach(Array(c.comingUp.enumerated()), id: \.element.id) { i, j in
                    Row(icon: "clock", title: j.name) { RollingText(text: j.nextRun.map { Fmt.future($0, now: now) } ?? "", countsDown: true) }
                        .tip(j.nextRun.map { "Next run \(absoluteTime($0))" } ?? "Next run unknown")
                    .transition(rowTransition(reduceMotion))
                }
            }
            .animation(Motion.pick(reduceMotion, Theme.rowSpring), value: c.comingUp.map(\.id))
            .padding(.horizontal, 14)
        case .noData: NoteLine("No schedule data").padding(.horizontal, 14)
        case .error: NoteLine("Schedule unreadable").padding(.horizontal, 14)
        default: EmptyView()
        }
    }
}

// MARK: Health

struct HealthSection: View {
    let snap: Snapshot
    @Environment(PulseModel.self) private var model

    var body: some View {
        let now = model.now(snap.generatedAt)
        let failing = snap.gateway == .down || !(snap.cron.value?.failed.isEmpty ?? true)
        CollapsibleSection(id: "health", title: "Health") {
            if failing { Circle().fill(Theme.problem).frame(width: 6, height: 6).accessibilityLabel("Problem") }
        } content: {
            GatewayRow(snap: snap)
            if case .ok(let c) = snap.cron {
                Row(icon: "arrow.triangle.2.circlepath", title: c.healthLine, titleColor: c.everyFailed > 0 ? Theme.problem : .primary) { EmptyView() }
                    .tip(HealthText.watchersTooltip)
                ForEach(c.failed) { j in
                    Row(icon: "xmark.octagon", tint: Theme.problem, title: j.name, titleColor: Theme.problem) {
                        Text(j.lastRun.map { "failed \(Fmt.past($0, now: now))" } ?? "failed")
                    }
                }
            }
            if let n = snap.lockedCount { Row(icon: "lock", title: HealthText.locked(n)) { EmptyView() }
                    .tip(HealthText.lockedTooltip) }
            if case .ok(let g) = snap.graph {
                Row(icon: "point.3.connected.trianglepath.dotted", title: HealthText.memory(recalls: g.recalls, blocked: g.denials)) { EmptyView() }
                    .tip(HealthText.memoryTooltip)
            }
        }
        .padding(.horizontal, 14)
    }
}

struct GatewayRow: View {
    let snap: Snapshot
    @Environment(PulseModel.self) private var model
    @Environment(PanelUIState.self) private var ui

    var body: some View {
        let r = model.restart
        let phase = ui.restartPhaseOverride ?? r.phase
        let now = model.now(snap.generatedAt)
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Image(systemName: "server.rack").font(.system(size: 11)).foregroundStyle(statusColor(phase)).frame(width: 14).accessibilityHidden(true)
                Text("Gateway").font(Theme.row)
                statusLabel(phase)
                Spacer(minLength: 6)
                if model.restartVisible { RestartPill(controller: r, phase: phase, forced: ui.restartPhaseOverride != nil) }
            }
            .frame(height: 24)
            .tip(gatewayHelp(now))
            if phase == .confirming, snap.liveChatCount > 0 {
                NoteLine("interrupts \(snap.liveChatCount) live chat\(snap.liveChatCount == 1 ? "" : "s")")
            }
            if case .failure(let msg) = phase { HStack { Text(msg).font(.system(size: 11)).foregroundStyle(Theme.problem).lineLimit(2); Spacer(); copyButton } }
            if phase == .notFound { HStack { Text("hermes not found").font(.system(size: 11)).foregroundStyle(Theme.problem); Spacer(); copyButton } }
        }
    }

    private func gatewayHelp(_ now: Date) -> String {
        if case .up(let u) = snap.gateway, let u { return "Hermes gateway · up since \(Fmt.started(now.addingTimeInterval(-u), now: now))" }
        return "Hermes gateway"
    }

    @ViewBuilder private func statusLabel(_ phase: RestartController.Phase) -> some View {
        let text = statusText(phase)
        Text(text.0).font(Theme.rowValue).foregroundStyle(statusColor(phase)).lineLimit(1).monospacedDigit().transaction { $0.animation = nil }
    }

    /// (text, uptime seconds when the text is an uptime)
    private func statusText(_ phase: RestartController.Phase) -> (String, Double?) {
        switch phase {
        case .restarting: return ("Restarting…", nil)
        case .success: return ("Back online", nil)
        default: break
        }
        switch snap.gateway {
        case .up(let u): return (u.map { "Up \(Fmt.elapsed($0))" } ?? "Up", u.map { $0.rounded(.down) })
        case .down: return ("Down", nil)
        case .unknown: return ("Unknown", nil)
        }
    }

    private func statusColor(_ phase: RestartController.Phase) -> Color {
        switch phase {
        case .restarting: return Theme.warn
        case .success: return Theme.ok
        case .failure, .notFound: return Theme.problem
        default: break
        }
        switch snap.gateway {
        case .up: return Theme.ok
        case .down: return Theme.problem
        case .unknown: return Theme.textSecondary
        }
    }

    private var copyButton: some View {
        PulseButton(kind: .pill, id: "restart.copy", help: "Copy the restart command", 
                    action: { ui.copy(RestartController.copyCommand) }) {
            Label("Copy command", systemImage: "doc.on.doc").font(.system(size: 11)).padding(.horizontal, 6).padding(.vertical, 2)
        }
        .foregroundStyle(Theme.textSecondary)
    }
}

// MARK: Restart control (one capsule that morphs through its phases)

struct RestartPill: View {
    let controller: RestartController
    let phase: RestartController.Phase
    let forced: Bool
    @Environment(PanelUIState.self) private var ui
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.isPreview) private var preview
    private var underline = State(initialValue: 1.0)
    private var shakes = State(initialValue: 0.0)
    private var flash = State(initialValue: 0.0)

    private var key: String {
        switch phase { case .idle: "idle"; case .confirming: "confirming"; case .restarting: "restarting"; case .success: "success"; case .failure, .notFound: "failure" }
    }
    private var label: String {
        switch phase { case .idle: ""; case .confirming: "Confirm?"; case .restarting: "Restarting"; case .success: "Back online"; case .failure, .notFound: "Failed" }
    }
    private var tint: Color {
        switch phase { case .idle: Theme.textSecondary; case .confirming, .restarting: Theme.warn; case .success: Theme.ok; case .failure, .notFound: Theme.problem }
    }
    private var fill: Color {
        switch phase {
        case .idle: .clear
        case .confirming: Theme.warn.opacity(0.16)
        case .restarting: Theme.warn.opacity(0.10)
        case .success: Theme.ok.opacity(0.14)
        case .failure, .notFound: Theme.problem.opacity(0.14)
        }
    }
    private var disabled: Bool { forced ? false : controller.isDisabled }

    var body: some View {
        PulseButton(kind: .pill, id: "restart", help: phase == .confirming ? "Click again within 3 s to restart" : "Restart the Hermes gateway (asks to confirm)",
                    a11y: "Restart the Hermes gateway", a11yHint: StatusAccessibility.restartHint,
                    keyboard: false,
                    action: { if forced || KeyboardPolicy.isRealMouseUp(isLeftMouseUp: NSApp.currentEvent?.type == .leftMouseUp) { controller.tap() } }) {
            ZStack { content.id(key).transition(.opacity.combined(with: .scale(scale: 0.92))) }
                .padding(.horizontal, phase == .idle ? 0 : 8).padding(.vertical, phase == .idle ? 0 : 3)
                .frame(minWidth: 24, minHeight: 24)
                .background(Capsule().fill(fill))
                .overlay(Capsule().fill(Theme.warn.opacity(flash.wrappedValue)).allowsHitTesting(false))
                .overlay { if phase == .confirming { Capsule().strokeBorder(Theme.warn.opacity(0.55), lineWidth: 1) } }
                .overlay(alignment: .bottom) {
                    if phase == .confirming {
                        Capsule().fill(Theme.warn).frame(height: 1.5).scaleEffect(x: max(0.001, underline.wrappedValue), anchor: .leading).padding(.horizontal, 8).padding(.bottom, 1)
                    }
                }
                .animation(Motion.pick(reduce, Motion.layout), value: key)
        }
        .disabled(disabled)
        .opacity(disabled && !forced && phase == .idle ? 0.45 : 1)
        .modifier(ShakeEffect(shakes: shakes.wrappedValue))
        .onChange(of: phase) { old, new in phaseChanged(old, new) }
        .onChange(of: controller.cancelCount) { _, _ in }
        .onAppear { if phase == .confirming { startCountdown(); announceConfirm() } }
    }

    @ViewBuilder private var content: some View {
        HStack(spacing: 4) {
            switch phase {
            case .idle: Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .medium))
            case .confirming: Image(systemName: "exclamationmark.arrow.circlepath").font(.system(size: 10))
            case .restarting: ProgressRing()
            case .success: Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).symbolEffect(.bounce, options: reduce ? .nonRepeating.speed(0) : .nonRepeating, value: phase == .success)
            case .failure, .notFound: Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
            }
            if phase == .restarting, reduce, ui.panelOpen {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text("Restarting" + String(repeating: ".", count: Int(ctx.date.timeIntervalSinceReferenceDate) % 3 + 1)).font(.system(size: 11))
                }
            } else if !label.isEmpty {
                Text(label).font(.system(size: 11))
            }
        }
        .foregroundStyle(tint)
    }

    private func phaseChanged(_ old: RestartController.Phase, _ new: RestartController.Phase) {
        if new == .confirming { startCountdown(); announceConfirm() }
        if old == .confirming, new == .idle {   // timed out or cancelled (Esc): never passed through restarting
            if reduce {
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { flash.wrappedValue = 0.25 }
                withAnimation(.easeOut(duration: 0.3)) { flash.wrappedValue = 0 }
            } else {
                withAnimation(.linear(duration: 0.36)) { shakes.wrappedValue += 1 }
            }
        }
    }

    private func announceConfirm() {
        guard !preview else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: StatusAccessibility.confirmAnnouncement, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    private func startCountdown() {
        guard !preview, !reduce else { underline.wrappedValue = 1; return }
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { underline.wrappedValue = 1 }
        Task { @MainActor in
            await Task.yield()
            withAnimation(.linear(duration: RestartController.confirmWindow)) { underline.wrappedValue = 0 }
        }
    }
}

// MARK: Spend

struct SpendSection: View {
    let snap: Snapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(PulseModel.self) private var model
    @Environment(PanelUIState.self) private var ui
    var body: some View {
        let s = snap.spend
        // The glyph exists only while today's baseline is partial; it vanishes by itself once a full day was observed.
        let partial: Date? = {
            switch model.flags.partial {
            case "off": return nil
            case "on", "open":
                return s.partialSince ?? Calendar.current.startOfDay(for: model.now(snap.generatedAt)).addingTimeInterval(55 * 60)
            default: return s.partialSince
            }
        }()
        let note = PartialNote.text(partialSince: partial)
        let line = spendLineText(today: Fmt.money(s.today), input: Fmt.tokens(s.todayTokens.input), output: Fmt.tokens(s.todayTokens.output), cache: Fmt.tokens(s.todayTokens.cache))
        CollapsibleSection(id: "spend", title: "Spend") {
            Text(Fmt.money(s.today)).numericFlow(s.today)
        } content: {
            Sparkline(values: s.days.map(\.cost), budget: model.prefs.showDailyBudget ? model.prefs.dailyBudget : nil)
            HStack(spacing: 4) {
                Text(line)
                    .font(.system(size: 11.5).monospacedDigit()).foregroundStyle(Theme.textSecondary).lineLimit(1).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading).frame(height: 24)
                    .tip(HealthText.spendTooltip)
                if let note {
                    Image(systemName: "info.circle").font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
                        .frame(width: 18, height: 24).contentShape(Rectangle())
                        .tip(note)
                        .onTapGesture { withAnimation(Motion.pick(reduceMotion, Motion.layout)) { ui.noteShown.toggle() } }
                        .accessibilityLabel("About these totals").accessibilityHint(note).accessibilityAddTraits(.isButton)
                }
            }
            // Inline caption: part of the layout, so the panel grows to fit and nothing is clipped.
            if let note, ui.noteShown || model.flags.partial == "open" {
                Text(note).font(.system(size: 11)).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .onTapGesture { withAnimation(Motion.pick(reduceMotion, Motion.layout)) { ui.noteShown = false } }
            }
            if case .ok(let d) = snap.db, d.degraded { NoteLine("snapshot mode") }
        }
        .padding(.horizontal, 14)
    }
}
