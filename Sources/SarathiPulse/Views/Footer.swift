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
            if ui.settingsOpen { SettingsDisclosure().transition(drawerTransition(reduce)) }
        }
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

struct SettingsDisclosure: View {
    @Environment(PulseModel.self) private var model
    @Environment(PanelUIState.self) private var ui

    private var loginRow: some View {
        let u = model.login.ui
        return VStack(alignment: .leading, spacing: 2) {
            Toggle("Open at login", isOn: Binding(get: { model.login.ui.isOn }, set: { on in
                if let err = model.login.set(on) { ui.showToast(err) }
            })).font(.system(size: 11.5))
            if let hint = u.hint { Text(hint).font(.system(size: 10.5)).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true) }
        }
        .onAppear { model.login.reload() }
    }

    private var folderRow: some View {
        let custom = !model.prefs.hermesFolder.isEmpty
        let shown = (model.paths.root.path as NSString).abbreviatingWithTildeInPath
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text("Hermes folder").font(.system(size: 11.5))
                Text(shown).font(.system(size: 11)).foregroundStyle(Theme.textSecondary).lineLimit(1).truncationMode(.middle)
                    .accessibilityLabel("Hermes folder, \(shown)")
            }
            HStack(spacing: 8) {
                PulseButton(kind: .pill, id: "settings.folder.choose", help: "Choose the Hermes folder", a11y: "Choose Hermes folder", action: { HermesFolderPicker.choose(model: model, ui: ui) }) {
                    Text("Choose…").font(.system(size: 11)).padding(.horizontal, 6).padding(.vertical, 2)
                }
                PulseButton(kind: .pill, id: "settings.folder.reset", help: "Use the automatic Hermes folder", a11y: "Reset Hermes folder", action: { Task { await model.setHermesFolder(nil) } }) {
                    Text("Reset").font(.system(size: 11)).padding(.horizontal, 6).padding(.vertical, 2)
                }
                .disabled(!custom).opacity(custom ? 1 : 0.45)
            }
            .foregroundStyle(Theme.textSecondary).padding(.horizontal, -6)
        }
    }

    var body: some View {
        @Bindable var prefs = model.prefs
        let shape = RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Show daily budget", isOn: $prefs.showDailyBudget).font(.system(size: 11.5))
            if prefs.showDailyBudget {
                Stepper(value: $prefs.dailyBudget, in: 1...500, step: 1) {
                    Text("Daily budget \(prefs.budgetText)").font(.system(size: 11.5)).monospacedDigit()
                }
            }
            Toggle(PlanText.toggleTitle(billingPresent: prefs.billingSeen), isOn: $prefs.showSpendInMenuBar).font(.system(size: 11.5))
            Toggle("Animate icon", isOn: $prefs.animateIcon).font(.system(size: 11.5))
            loginRow
            folderRow
        }
        .toggleStyle(.switch).controlSize(.small)
        .padding(10)
        .background(Theme.cardFill, in: shape)
        .overlay(shape.strokeBorder(LinearGradient(colors: [Theme.innerTop.opacity(0.9), Theme.innerBottom], startPoint: .top, endPoint: .bottom), lineWidth: 1))
        .surface(.card, "settings")
    }
}
