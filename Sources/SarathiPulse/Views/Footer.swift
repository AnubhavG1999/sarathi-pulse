import SwiftUI
import AppKit
import PulseCore

struct FooterView: View {
    @Environment(PulseModel.self) private var model
    @Environment(PanelUIState.self) private var ui
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        let logsExist = FolderChecks.isPlainDirectory(model.paths.logsDir)
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                button("Hermes", "macwindow", id: "footer.hermes", help: HermesApp.tooltip, a11y: "Open Hermes") { openHermes() }
                button("Logs", "doc.text.magnifyingglass", id: "footer.logs", help: "Open the Hermes logs folder in Finder", a11y: "Open logs folder") {
                    // Reveal only, never open: a path inside a chosen folder must not be able to launch anything.
                    let dir = model.paths.logsDir
                    if FolderChecks.isPlainDirectory(dir) { NSWorkspace.shared.activateFileViewerSelecting([dir]) } else { ui.showToast(LogsFolder.unavailableMessage) }
                }
                .disabled(!logsExist).opacity(logsExist ? 1 : 0.45)
                button("Quit", "power", id: "footer.quit", help: "Quit Sarathi Pulse (⌘Q)", a11y: "Quit Sarathi Pulse") { NSApp.terminate(nil) }
                Spacer()
                PulseButton(kind: .icon, id: "footer.settings", help: "Settings", a11y: "Settings", a11yValue: ui.settingsOpen ? "expanded" : "collapsed",
                            action: { withAnimation(Motion.pick(reduce, Motion.layout)) { ui.settingsOpen.toggle() } }) {
                    Image(systemName: "gearshape").font(.system(size: 11)).padding(5).accessibilityHidden(true)
                }
                .foregroundStyle(ui.settingsOpen ? Theme.accentStart : Theme.textSecondary)
            }
            .padding(.horizontal, -6)   // pill padding must not shift the visual inset
            if ui.settingsOpen {
                // Same reveal as a CollapsibleSection body: clipped slide + fade from the top (fade only with Reduce Motion).
                SettingsDisclosure()
                    .padding(.horizontal, 8).clipped().padding(.horizontal, -8)   // clip slides, keep hover bleed
                    .transition(drawerTransition(reduce))
            }
        }
        .animation(Motion.pick(reduce, Motion.layout), value: ui.settingsOpen)
        .padding(.horizontal, 14)
    }

    private func openHermes() {
        let url = HermesApp.resolve(bundleLookup: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: HermesApp.bundleID) }, root: model.paths.root,
                                 excludedFolders: [model.prefs.hermesFolder, ProcessInfo.processInfo.environment["HERMES_HOME"] ?? ""])
        guard let url else { ui.showToast(HermesApp.notFoundMessage); return }
        NSWorkspace.shared.open(url)   // launches, or activates and raises the running app
    }

    private func button(_ title: String, _ icon: String, id: String, help: String, a11y: String, _ action: @escaping () -> Void) -> some View {
        PulseButton(kind: .pill, id: id, help: help, a11y: a11y, action: action) {
            Label(title, systemImage: icon).font(.system(size: 11)).labelStyle(.titleAndIcon).padding(.horizontal, 6).padding(.vertical, 3)
        }
        .foregroundStyle(Theme.textSecondary)
    }
}

/// Settings, drawn as one more panel section: a hairline, a section title, then `Row`s (SF Symbol, Theme.row title) whose
/// trailing control is a compact switch or a +/- stepper. Each switch row is a `PulseButton` (hover, press, keyboard focus,
/// Return/Space), so the whole row toggles, like the helper rows open their drawers.
struct SettingsDisclosure: View {
    @Environment(PulseModel.self) private var model
    @Environment(PanelUIState.self) private var ui
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        let prefs = model.prefs
        let login = model.login.ui
        VStack(alignment: .leading, spacing: 2) {
            Hairline().padding(.horizontal, -14).padding(.bottom, 8)   // same inset rule as between sections
            Text("Settings").font(Theme.sectionHeader).foregroundStyle(Color.secondary).lineLimit(1)
                .frame(height: 20).accessibilityAddTraits(.isHeader)
            switchRow("settings.budget", icon: "dollarsign.circle", title: "Show daily budget", on: prefs.showDailyBudget,
                      help: "Show today's spend against a daily budget") {
                withAnimation(Motion.pick(reduce, Theme.rowSpring)) { prefs.showDailyBudget.toggle() }
            }
            if prefs.showDailyBudget {
                Row(icon: "banknote", title: "Daily budget") { BudgetStepper(prefs: prefs) }
                    // One adjustable element for VoiceOver (VO-Up/Down); the two buttons stay for mouse and keyboard.
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Daily budget")
                    .accessibilityValue(prefs.budgetText)
                    .accessibilityAdjustableAction { dir in
                        switch dir {
                        case .increment: prefs.dailyBudget = SettingsLogic.stepBudget(prefs.dailyBudget, up: true)
                        case .decrement: prefs.dailyBudget = SettingsLogic.stepBudget(prefs.dailyBudget, up: false)
                        @unknown default: break
                        }
                    }
                    .transition(rowTransition(reduce))
            }
            switchRow("settings.menubar", icon: "menubar.rectangle", title: PlanText.toggleTitle(billingPresent: prefs.billingSeen),
                      on: prefs.showSpendInMenuBar, help: "Show the amount next to the menu bar dot") { prefs.showSpendInMenuBar.toggle() }
            switchRow("settings.animate", icon: "dot.radiowaves.left.and.right", title: "Animate icon", on: prefs.animateIcon,
                      help: "Ripple the menu bar dot while Hermes is busy") { prefs.animateIcon.toggle() }
            switchRow("settings.login", icon: "person.crop.circle", title: "Open at login", on: login.isOn,
                      help: "Start Sarathi Pulse when you log in") {
                if let err = model.login.set(!model.login.ui.isOn) { ui.showToast(err) }
            }
            if let hint = login.hint {
                Text(hint).font(.system(size: 11)).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 22).padding(.bottom, 2)
                    .transition(rowTransition(reduce))
            }
            Hairline().padding(.horizontal, -14).padding(.vertical, 4)
            folderRow
        }
        .animation(Motion.pick(reduce, Theme.rowSpring), value: prefs.showDailyBudget)
        .animation(Motion.pick(reduce, Theme.rowSpring), value: login.hint)
        .onAppear { model.login.reload() }
    }

    private func switchRow(_ id: String, icon: String, title: String, on: Bool, help: String, _ toggle: @escaping () -> Void) -> some View {
        PulseButton(kind: .row, id: id, help: help, a11y: title, a11yValue: on ? "on" : "off", action: toggle) {
            Row(icon: icon, title: title, minScale: 0.85) { PulseSwitch(on: on) }
        }
        .accessibilityAddTraits(.isToggle)
    }

    private var folderRow: some View {
        let custom = !model.prefs.hermesFolder.isEmpty
        let shown = (model.paths.root.path as NSString).abbreviatingWithTildeInPath
        return VStack(alignment: .leading, spacing: 0) {
            Row(icon: "folder", title: "Hermes folder") {
                HStack(spacing: 4) {
                    PulseButton(kind: .pill, id: "settings.folder.choose", help: "Choose the Hermes folder", a11y: "Choose Hermes folder", action: { HermesFolderPicker.choose(model: model, ui: ui) }) {
                        Text("Choose…").font(.system(size: 11)).padding(.horizontal, 6).padding(.vertical, 2)
                    }
                    PulseButton(kind: .pill, id: "settings.folder.reset", help: "Use the automatic Hermes folder", a11y: "Reset Hermes folder", action: { Task { await model.setHermesFolder(nil) } }) {
                        Text("Reset").font(.system(size: 11)).padding(.horizontal, 6).padding(.vertical, 2)
                    }
                    .disabled(!custom).opacity(custom ? 1 : 0.45)
                }
                .padding(.trailing, -6)   // pill padding must not shift the right edge
            }
            .accessibilityElement(children: .contain)
            Text(shown).font(Theme.drawerText).foregroundStyle(Theme.textTertiary).lineLimit(1).truncationMode(.middle)
                .padding(.leading, 22).frame(maxWidth: .infinity, alignment: .leading)
                .tip(custom ? "Chosen in Settings" : "Found automatically")
                .accessibilityLabel("Hermes folder, \(shown)")
        }
    }
}

/// Compact on/off switch (26 x 14, a `Radius.pill` capsule). Purely visual: the enclosing row button is the control, so hover,
/// press and keyboard focus follow the PulseButton conventions. "On" uses the accent gradient; the knob slides with
/// `Motion.lift` (no knob movement with Reduce Motion; the fill still fades). No shadow (it animates), a hairline ring on the knob instead.
struct PulseSwitch: View {
    let on: Bool
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.colorSchemeContrast) private var contrast
    static let size = CGSize(width: 26, height: 14)
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.pill, style: .continuous)
        let knob: CGFloat = Self.size.height - 4
        ZStack(alignment: .leading) {
            shape.fill(Theme.switchOff)
            shape.fill(Theme.accentGradient).opacity(on ? 1 : 0)
            shape.strokeBorder(contrast == .increased ? Color.primary.opacity(on ? 0.35 : 0.6) : (on ? Color.clear : Theme.hoverStroke), lineWidth: 1)
            Circle().fill(Color.white)
                .overlay(Circle().strokeBorder(Color.black.opacity(contrast == .increased ? 0.35 : 0.12), lineWidth: 0.5))
                .frame(width: knob, height: knob)
                .offset(x: on ? Self.size.width - knob - 2 : 2)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .animation(reduce ? nil : Motion.lift, value: on)
        .accessibilityHidden(true)
    }
}

/// - [ $8 ] + : two icon buttons (real PulseButtons: hover, press, keyboard focus) around the amount, in a Radius.pill well.
/// Steps of $1 within $1...$500 (`SettingsLogic.stepBudget`); a button at its limit is disabled.
struct BudgetStepper: View {
    let prefs: Prefs
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.pill, style: .continuous)
        HStack(spacing: 0) {
            step(up: false)
            Text(prefs.budgetText).font(Theme.rowValue).foregroundStyle(.primary).lineLimit(1).fixedSize()
                .frame(minWidth: 34).numericFlow(prefs.dailyBudget)
                .accessibilityLabel("Daily budget \(prefs.budgetText)")
            step(up: true)
        }
        .padding(1)
        .background(shape.fill(Theme.cardFill))
        .overlay(shape.strokeBorder(contrast == .increased ? Color.primary.opacity(0.5) : Theme.hairline, lineWidth: 1))
    }

    private func step(up: Bool) -> some View {
        let can = SettingsLogic.canStep(prefs.dailyBudget, up: up)
        return PulseButton(kind: .icon, id: up ? "settings.budget.plus" : "settings.budget.minus",
                           help: up ? "Raise the daily budget by $1" : "Lower the daily budget by $1",
                           a11y: up ? "Increase daily budget" : "Decrease daily budget", a11yValue: prefs.budgetText,
                           action: { prefs.dailyBudget = SettingsLogic.stepBudget(prefs.dailyBudget, up: up) }) {
            Image(systemName: up ? "plus" : "minus").font(.system(size: 9, weight: .bold))
                .frame(width: 18, height: 16).contentShape(Rectangle())
        }
        .foregroundStyle(Theme.textSecondary)
        .disabled(!can).opacity(can ? 1 : 0.45)
    }
}
