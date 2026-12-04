import SwiftUI
import AppKit
import Observation
import PulseCore

/// Owns the menu bar item and the panel. No MenuBarExtra: the status item, its content and the panel window are all ours,
/// so there is no system shell (outline, corner mask, tint) around the panel.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static var shared: AppDelegate?
    private var item: NSStatusItem?
    private var panel: PanelController?
    private var lastStatusKey = ""

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.item = item
        guard let button = item.button else { return }
        button.imagePosition = .imageLeading
        button.target = self
        button.action = #selector(toggle(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        IconAnimator.buttonOverride = button
        let model = PulseModel.shared      // starts polling; the status button already exists for the ripple layer
        panel = PanelController(model: model, item: item)
        track(model)
        if DebugFlags.openPanel(args: CommandLine.arguments) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in MainActor.assumeIsolated { self?.panel?.open() } }
        }
    }

    func applicationWillTerminate(_ notification: Notification) { panel?.close() }

    @objc private func toggle(_ sender: Any?) {
        let e = NSApp.currentEvent
        let action = StatusClick.action(isRightMouseUp: e?.type == .rightMouseUp, isLeftMouseUp: e?.type == .leftMouseUp,
                                        control: e?.modifierFlags.contains(.control) == true)
        if action == .menu { showMenu() } else { panel?.toggle() }
    }

    /// Right / ctrl-click: close the panel, then let the system run the menu on the status item (it owns the highlight).
    private func showMenu() {
        panel?.close()
        guard let item, let button = item.button else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ sel: Selector, key: String = "") {
            let m = NSMenuItem(title: title, action: sel, keyEquivalent: key); m.target = self; menu.addItem(m)
        }
        add("Refresh now", #selector(menuRefresh))
        add("Settings…", #selector(menuSettings))
        add("About Sarathi Pulse", #selector(menuAbout))
        menu.addItem(.separator())
        add("Quit", #selector(menuQuit))
        item.menu = menu
        button.performClick(nil)
        item.menu = nil
        button.highlight(false)
    }

    @objc private func menuRefresh() {
        let model = PulseModel.shared
        model.ui.refreshToken += 1
        Task { await model.refresh() }
    }

    @objc private func menuSettings() {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                PulseModel.shared.ui.settingsOpen = true
                self?.panel?.open()
            }
        }
    }

    @objc private func menuAbout() {
        NSApp.activate(ignoringOtherApps: true)
        let credits = NSAttributedString(string: AboutInfo.credits, attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor])
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Sarathi Pulse", .applicationVersion: AboutInfo.version, .version: AboutInfo.build, .credits: credits,
        ])
    }

    @objc private func menuQuit() { NSApp.terminate(nil) }

    /// Re-applies the button content whenever something it reads changes (no timers, no per-tick work).
    private func track(_ model: PulseModel) {
        withObservationTracking {
            applyStatus(model)
        } onChange: { [weak self] in
            Task { @MainActor in self?.track(model) }
        }
    }

    // Title styling lives in `StatusTitle` so the `--render-menubar` QA sheet draws exactly what the status item shows.
    private func applyStatus(_ model: PulseModel) {
        guard let button = item?.button else { return }
        let spec = model.menuBarSpec
        let layered = model.animator.mode == .layer && spec.shape.isActive
        let frame = layered ? -1 : model.animator.frame      // the frame is read (and tracked) only in the 6 fps fallback
        var amount: String?
        var over = false
        var tip = ""
        let found = model.homeValid
        let display = model.billingDisplay
        var planA11y: String?
        if let s = model.snapshot, s.hermesFound, case .ok = s.db {
            // The text is a dollar amount, or the most-used plan window's percentage on the subscription.
            let t = MenuBarText.make(display: display, spend: s.spend, budget: model.prefs.dailyBudget, showBudget: model.prefs.showDailyBudget,
                                     show: model.prefs.showSpendInMenuBar, now: model.now(s.generatedAt))
            amount = t.text; over = t.amber; tip = t.tooltip
            if case .plan(let p) = display, let b = p.binding { planA11y = PlanText.accessibility(b) }
        }
        let mode: String = switch display { case .dollars: "d"; case .plan: "p"; case .apiKey(let f): f == nil ? "a" : "f" }
        // The tooltip is not part of the key: in plan mode it holds a "resets in 3h 20m" countdown that changes every minute,
        // and it must not rebuild the attributed title or reposition an open panel. Setting it alone is cheap.
        let newTip: String? = tip.isEmpty ? nil : tip
        if button.toolTip != newTip { button.toolTip = newTip }
        let key = "\(found)|\(spec.shape)|\(spec.tone)|\(frame)|\(mode)|\(amount ?? "-")|\(over)|\(planA11y ?? "-")"
        guard key != lastStatusKey else { return }
        lastStatusKey = key

        button.image = layered ? IconRenderer.dotImage(spec) : IconRenderer.image(spec, frame: frame)
        if let amount {
            button.attributedTitle = StatusTitle.attributed(amount, amber: over)
            button.imagePosition = .imageLeading
        } else {
            button.attributedTitle = NSAttributedString(string: "")
            button.imagePosition = .imageOnly
        }
        button.setAccessibilityLabel(StatusAccessibility.label)
        button.setAccessibilityValue(StatusAccessibility.value(word: spec.shape.word, spend: display.isPlan ? nil : amount, hermesFound: found,
                                                               plan: planA11y, fallback: display.fallback != nil))
        if panel?.isOpen == true { DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.panel?.reposition() } } }
    }
}

/// Borderless, non-activating panel that can still become key (keyboard handling) without activating the app.
final class PulsePanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

@MainActor
final class PanelController: NSObject {
    private let model: PulseModel
    private let item: NSStatusItem
    private var panel: PulsePanel?
    private var hosting: NSView?
    private var height: CGFloat = 400
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    static let width: CGFloat = PanelSizing.width

    init(model: PulseModel, item: NSStatusItem) {
        self.model = model; self.item = item
        super.init()
        model.ui.closePanel = { [weak self] in self?.close() }
        model.ui.contentHeightChanged = { [weak self] h in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.contentHeightChanged(h) } }
        }
    }

    var isOpen: Bool { panel?.isVisible == true }
    func toggle() { isOpen ? close() : open() }

    // MARK: build

    private func build() -> PulsePanel {
        let root = QuietHostingView(rootView: PanelView().environment(model))
        root.sizingOptions = []                 // the window owns the size; SwiftUI must not impose min/max on it
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.clear.cgColor     // the glass is the only surface

        let size = NSSize(width: Self.width, height: height)
        let container = NSView(frame: NSRect(origin: .zero, size: size))
        container.wantsLayer = true
        container.layer?.cornerRadius = Radius.panel
        container.layer?.cornerCurve = .continuous
        container.layer?.masksToBounds = true
        container.layer?.borderWidth = 0
        container.layer?.backgroundColor = nil

        let surface: NSView
        if #available(macOS 26, *), !FX.noGlass {
            let g = NSGlassEffectView()
            g.cornerRadius = Radius.panel
            g.wantsLayer = true
            g.layer?.cornerRadius = Radius.panel
            g.layer?.cornerCurve = .continuous
            g.layer?.borderWidth = 0
            root.frame = NSRect(origin: .zero, size: size)
            root.autoresizingMask = [.width, .height]
            g.contentView = root
            surface = g
        } else {
            let v = NSVisualEffectView()
            v.material = .popover; v.blendingMode = .behindWindow; v.state = .active
            root.frame = NSRect(origin: .zero, size: size)
            root.autoresizingMask = [.width, .height]
            v.addSubview(root)
            surface = v
        }
        surface.frame = container.bounds
        surface.autoresizingMask = [.width, .height]
        container.addSubview(surface)

        let p = PulsePanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false      // the glass edge + hairline define the shape; no system shadow around a transparent panel
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = false
        p.isReleasedWhenClosed = false
        p.animationBehavior = .none
        p.isMovable = false
        p.contentView = container
        p.onCancel = { [weak self] in self?.close() }
        hosting = root
        panel = p
        return p
    }

    // MARK: open / close

    func open() {
        guard let button = item.button, let bw = button.window, !isOpen else { return }
        let first = panel == nil
        let p = panel ?? build()
        model.panelVisible = true               // swaps the (empty) closed tree for the real one before measuring
        if first, let hosting {
            hosting.layoutSubtreeIfNeeded()
            let h = hosting.fittingSize.height
            if h > 1 { height = PanelSizing.displayHeight(content: h, maxHeight: model.ui.maxHeight) }
        }
        place(p, animate: false)
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        p.alphaValue = reduce ? 1 : 0
        p.orderFrontRegardless()
        p.makeKey()
        if let hosting { p.makeFirstResponder(hosting) }
        if !reduce { NSAnimationContext.runAnimationGroup({ $0.duration = 0.12; p.animator().alphaValue = 1 }, completionHandler: { p.invalidateShadow() }) }
        p.invalidateShadow()
        DispatchQueue.main.async { p.invalidateShadow() }
        button.highlight(true)
        installMonitors(buttonWindow: bw)
        Task { await model.refresh() }
        if WindowDump.enabled(args: CommandLine.arguments, env: ProcessInfo.processInfo.environment) { dump(p) }
    }

    func close() {
        removeMonitors()
        guard let p = panel, p.isVisible else { model.panelVisible = false; item.button?.highlight(false); return }
        model.panelVisible = false
        p.orderOut(nil)
        item.button?.highlight(false)
    }

    // MARK: placement

    private func place(_ p: NSPanel, animate: Bool) {
        guard let button = item.button, let bw = button.window else { return }
        let b = bw.convertToScreen(button.convert(button.bounds, to: nil))
        let screens = NSScreen.screens
        let visible: CGRect
        if let s = bw.screen ?? (screens.isEmpty ? nil : screens[PanelPlacement.screenIndex(for: CGPoint(x: b.midX, y: b.midY), frames: screens.map(\.visibleFrame))]) {
            visible = s.visibleFrame
        } else { visible = CGRect(x: 0, y: 0, width: 1440, height: 900) }
        let maxH = PanelSizing.maxHeight(visibleHeight: visible.height)
        if abs(model.ui.maxHeight - maxH) > 0.5 { model.ui.maxHeight = maxH }
        let f = PanelPlacement.frame(button: b, size: CGSize(width: Self.width, height: min(height, maxH)), visible: visible)
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if animate && !reduce && !FX.noResizeAnim && p.isVisible {
            // Async animator group (never the synchronous setFrame animation); the content animates itself.
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.18
                ctx.allowsImplicitAnimation = true
                p.animator().setFrame(f, display: true)
            }, completionHandler: { p.invalidateShadow() })
        } else {
            p.setFrame(f, display: true)
            DispatchQueue.main.async { p.invalidateShadow() }
        }
    }

    /// Re-anchors the open panel under the status item (its frame changes when the spend text appears or widens).
    func reposition() { if let p = panel, p.isVisible { place(p, animate: false) } }

    private func contentHeightChanged(_ h: CGFloat) {
        guard h > 1, abs(h - height) > 0.5 else { return }
        height = h
        if let p = panel, p.isVisible { place(p, animate: true) }
    }

    // MARK: dismissal

    private func installMonitors(buttonWindow: NSWindow) {
        removeMonitors()
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self, weak buttonWindow] event in
            MainActor.assumeIsolated {
                guard let self, let w = event.window else { return }
                let inside = w === self.panel || w === buttonWindow || w.parent === self.panel
                if !inside { self.close() }
            }
            return event
        }
        let ws = NSWorkspace.shared.notificationCenter, nc = NotificationCenter.default
        let me = Bundle.main.bundleIdentifier
        observers.append((ws, ws.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }))
        observers.append((ws, ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { if app?.bundleIdentifier != me, app?.processIdentifier != getpid() { self?.close() } }
        }))
        observers.append((nc, nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }))
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            observers.append((ws, ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            }))
        }
        if let p = panel {
            observers.append((nc, nc.addObserver(forName: NSWindow.didResignKeyNotification, object: p, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            }))
        }
    }

    private func removeMonitors() {
        if let m = globalMonitor { NSEvent.removeMonitor(m) }
        if let m = localMonitor { NSEvent.removeMonitor(m) }
        globalMonitor = nil; localMonitor = nil
        observers.forEach { $0.0.removeObserver($0.1) }
        observers = []
    }

    // MARK: debug

    private func dump(_ p: NSWindow) {
        func chain(_ v: NSView?) -> [String] {
            guard let v else { return [] }
            return [String(describing: type(of: v))] + chain(v.subviews.first)
        }
        let alpha = p.backgroundColor.usingColorSpace(.deviceRGB).map { Double($0.alphaComponent) }
        var extra: [String] = []
        func walk(_ v: NSView, _ depth: Int) {
            let name = String(describing: type(of: v))
            if #available(macOS 26, *), let g = v as? NSGlassEffectView { extra.append("glassCornerRadius=\(g.cornerRadius)") }
            if let l = v.layer {
                if v === p.contentView { extra.append("containerCornerRadius=\(l.cornerRadius) curve=\(l.cornerCurve.rawValue)") }
                if l.borderWidth != 0 { extra.append("borderWidth[\(name)]=\(l.borderWidth)") }
                if l.backgroundColor != nil { extra.append("backgroundColor[\(name)]=set") }
            }
            v.subviews.forEach { walk($0, depth + 1) }
        }
        if let cv = p.contentView { walk(cv, 0) }
        let line = WindowDump.report(isOpaque: p.isOpaque, backgroundAlpha: alpha, hasShadow: p.hasShadow, styleMask: p.styleMask.rawValue,
                                     frameSubviews: chain(p.contentView), extra: extra)
        FileHandle.standardError.write(Data("\(line) class=\(type(of: p)) level=\(p.level.rawValue) alpha=\(p.alphaValue)\n".utf8))
    }
}


/// The panel never changes the pointer (native menu panels keep the arrow). SwiftUI's hosting view re-sets the
/// cursor from `cursorUpdate` on display cycles, and with an accessibility-styled pointer every `NSCursor.set`
/// rebuilds the pointer image on the CPU (measured: 15-50% CPU while hovering the open panel). So: no cursor work.
final class QuietHostingView<Content: View>: NSHostingView<Content> {
    override func cursorUpdate(with event: NSEvent) { /* intentionally empty */ }
    override func resetCursorRects() { /* no cursor rects */ }
}
