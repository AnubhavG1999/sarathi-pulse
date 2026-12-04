import AppKit
import Observation
import PulseCore
import ServiceManagement

struct AppConfig {
    var rootOverride: String?
    var previewPath: String?
    var appearanceDark = true
    var fixedNow: Date?
    var flags = PreviewFlags()

    static func parse(_ args: [String]) -> AppConfig {
        var c = AppConfig()
        func value(_ flag: String) -> String? { args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
        c.rootOverride = value("--root")
        c.previewPath = value("--render-preview")
        c.appearanceDark = (value("--appearance") ?? "dark") != "light"
        c.fixedNow = value("--now").flatMap(Double.init).map(Date.init(timeIntervalSince1970:))
        // QA flags only mean something in preview mode.
        if c.previewPath != nil { c.flags = PreviewFlags.parse(args) }
        return c
    }
    static let current = AppConfig.parse(CommandLine.arguments)
}

/// Used whenever `--root` points the app at a fixture tree: never starts the real `hermes`.
struct DryRunLauncher: ProcessLauncher {
    func run(_ spec: LaunchSpec) async -> LaunchResult { LaunchResult(exitCode: 0) }
}

@MainActor final class LiveChatBox { var value = 0 }

@MainActor @Observable
final class PulseModel {
    static let shared = PulseModel(config: .current)

    private(set) var snapshot: Snapshot?
    private(set) var liveTracker = LiveTracker()
    private(set) var displayState: PulseState = .idle
    var panelVisible = false { didSet { if panelVisible != oldValue { ui.setPanelOpen(panelVisible); restartLoop() } } }
    let prefs: Prefs
    let animator = IconAnimator()
    let restart: RestartController
    let ui = PanelUIState()
    @ObservationIgnored let liveChats = LiveChatBox()
    private(set) var paths: HermesPaths
    private(set) var home: ResolvedHome
    let login: LoginItemController
    @ObservationIgnored private let rootState = RootState()
    @ObservationIgnored private let config: AppConfig
    @ObservationIgnored private let persistSpend: Bool
    /// False when no valid Hermes folder exists: the panel shows the "Hermes not found" card.
    var homeValid: Bool { home.isValid }
    var restartVisible: Bool { HermesHomeResolver.restartVisible(home, home: NSHomeDirectory()) }
    /// Set only in preview mode so elapsed times are deterministic.
    let fixedNow: Date?
    /// QA render flags (preview mode only).
    let flags: PreviewFlags

    @ObservationIgnored private var loader: SnapshotLoader
    @ObservationIgnored private var hysteresis = Hysteresis()
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var inFlight = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init(config: AppConfig, prefs: Prefs? = nil, loader: SnapshotLoader? = nil, autoStart: Bool? = nil) {
        let prefs = prefs ?? Prefs(persist: config.previewPath == nil)
        self.prefs = prefs
        let env = ProcessInfo.processInfo.environment
        let staleSaved = config.rootOverride == nil && SavedFolder.isStale(saved: prefs.hermesFolder)
        if staleSaved { prefs.hermesFolder = "" }
        let home = HermesHomeResolver.resolve(rootArg: config.rootOverride, saved: prefs.hermesFolder, env: env, home: NSHomeDirectory())
        self.home = home
        let paths = HermesPaths(root: home.root)
        self.paths = paths
        self.config = config
        self.fixedNow = config.fixedNow
        self.flags = config.flags
        self.login = LoginItemController(live: config.previewPath == nil)
        // History is persisted only by the real app on the real root; previews, fixtures and tests keep it in memory.
        let persistSpend = config.previewPath == nil && config.rootOverride == nil
        self.persistSpend = persistSpend
        self.loader = loader ?? SnapshotLoader(paths: paths, spendHistory: persistSpend ? SpendHistoryStore(url: SpendHistoryStore.url(forRoot: paths.root)) : nil)
        let rootState = self.rootState
        rootState.allowReal = LauncherPolicy.useRealLauncher(rootOverride: config.rootOverride, env: env, home: NSHomeDirectory(), resolvedRoot: paths.root.path)
        rootState.pidFile = paths.gatewayPid
        let home0 = NSHomeDirectory()
        let liveChats = self.liveChats
        self.restart = RestartController(
            launcher: GuardedLauncher(allowReal: { rootState.allowReal }, dryRunSucceeds: config.rootOverride != nil),
            readPID: { ProcessScanner.readPID(rootState.pidFile) },
            liveChatCount: { liveChats.value },
            resolveBinary: {
                // allowReal is deliberately read here and again at launch time (GuardedLauncher): a folder switch in between fails safe.
                guard rootState.allowReal else { return "/dry-run/hermes" }
                let (configured, chosen) = await MainActor.run { (prefs.hermesPath, prefs.hermesFolder) }
                let hermesHome = ProcessInfo.processInfo.environment["HERMES_HOME"] ?? ""
                return await HermesBinary.resolve(configured: configured, home: home0, excludedFolders: [chosen, hermesHome], allowLoginShell: true,
                                                  which: { await HermesBinary.whichViaLoginShell() })
            })
        if config.previewPath != nil {
            prefs.collapse = CollapseSet(config.flags.collapse)
            if config.flags.hideBudget { prefs.showDailyBudget = false }
            if let b = config.flags.budget { prefs.dailyBudget = b }
            ui.apply(config.flags)
        }
        if staleSaved { ui.showToast(SavedFolder.invalidMessage) }
        if autoStart ?? (config.previewPath == nil) { start() }
    }

    func now(_ fallback: Date) -> Date { fixedNow ?? fallback }

    /// A chat/helper session is live (drives the 2 s poll cadence while the panel is closed).
    var hasLiveSession: Bool { snapshot?.liveSessions.isEmpty == false || displayState.isActive }

    var billingDisplay: BillingDisplay { snapshot?.billingDisplay ?? .dollars }

    /// Dollar figure shown next to the budget: API-key spend on the API key, the 1.0.0 total otherwise.
    var spendPresentation: SpendPresentation {
        let s = snapshot?.spend ?? .empty
        return SpendPresentation.make(today: billingDisplay.isAPIKey ? s.apiToday : s.today, budget: prefs.dailyBudget, showBudget: prefs.showDailyBudget)
    }

    /// Colour and shape of the menu bar dot.
    var menuBarSpec: MenuBarIconSpec {
        let s = snapshot
        let d = billingDisplay
        return MenuBarStatus.spec(state: displayState, hermesFound: s?.hermesFound ?? true, gateway: s?.gateway ?? .unknown,
                                  today: BillingDeriver.budgetFigure(d, spend: s?.spend ?? .empty), budget: prefs.dailyBudget,
                                  showBudget: prefs.showDailyBudget, billing: d)
    }

    // MARK: polling
    private func start() {
        restartLoop()
        let nc = NSWorkspace.shared.notificationCenter
        observers.append(nc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.pollTask?.cancel(); self?.pollTask = nil }
        })
        observers.append(nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.restartLoop() }
        })
    }

    private func restartLoop() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                guard let self else { return }
                let secs = PollPolicy.interval(panelOpen: self.panelVisible, live: self.hasLiveSession)
                try? await Task.sleep(for: .seconds(secs), tolerance: .seconds(secs * 0.2))
            }
        }
    }

    private func tick() async {
        guard !inFlight else { return }
        inFlight = true; defer { inFlight = false }
        await refresh()
    }

    /// Saves (or clears, with nil) the custom Hermes folder and refreshes at once with a clean spend history.
    func setHermesFolder(_ path: String?) async {
        prefs.hermesFolder = path ?? ""
        reresolve(force: true)
        await refresh()
    }

    /// Re-reads the resolution order (cheap: a few stat calls). A changed root gets a fresh loader and its own history file.
    private func reresolve(force: Bool = false) {
        guard config.rootOverride == nil else { return }
        if SavedFolder.isStale(saved: prefs.hermesFolder) {
            prefs.hermesFolder = ""
            ui.showToast(SavedFolder.invalidMessage)
        }
        let r = HermesHomeResolver.resolve(rootArg: nil, saved: prefs.hermesFolder, env: ProcessInfo.processInfo.environment, home: NSHomeDirectory())
        let changed = r.root != home.root
        if r != home { home = r }
        guard changed || force else { return }
        paths = HermesPaths(root: r.root)
        rootState.pidFile = paths.gatewayPid
        rootState.allowReal = LauncherPolicy.useRealLauncher(rootOverride: nil, env: ProcessInfo.processInfo.environment, home: NSHomeDirectory(), resolvedRoot: r.root.path)
        if changed {
            loader = SnapshotLoader(paths: paths, spendHistory: persistSpend ? SpendHistoryStore(url: SpendHistoryStore.url(forRoot: r.root)) : nil)
            snapshot = nil; liveTracker = LiveTracker()
        }
    }

    func refresh() async {
        reresolve()
        let now = fixedNow ?? Date()
        if !home.isValid {
            snapshot = SnapshotLoader.notFound(now: now)
            liveChats.value = 0
            if displayState != .idle { displayState = .idle }
            animator.update(active: false, spec: menuBarSpec)
            return
        }
        let snap = await loader.load(now: now, prefs: LoaderPrefs(gatewayPatterns: prefs.gatewayPatterns, psInterval: panelVisible ? 5 : 10))
        // An unchanged snapshot is not assigned while the panel is closed: nothing observes it, and SwiftUI must not re-render.
        if let old = snapshot, old.sameContent(as: snap) { if panelVisible { snapshot = snap } } else { snapshot = snap }
        if !prefs.billingSeen, config.previewPath == nil, let b = snap.billing, BillingDeriver.countsAsSeen(b, now: now) { prefs.billingSeen = true }
        liveChats.value = snap.liveChatCount
        liveTracker.observe(live: Set(snap.liveSessions.filter { now.timeIntervalSince($0.lastActivity) <= LiveTracker.window }.map(\.id)), now: now)
        let shown = hysteresis.apply(snap.derived.state, now: now)
        if shown != displayState { displayState = shown }
        animator.update(active: menuBarSpec.shape.isActive && prefs.animateIcon, spec: menuBarSpec)
        restart.tick()
    }
}

/// Root-dependent state read by the restart machinery from any thread.
final class RootState: @unchecked Sendable {
    private let lock = NSLock()
    private var _allow = false
    private var _pid = URL(fileURLWithPath: "/dev/null")
    var allowReal: Bool { get { lock.withLock { _allow } } set { lock.withLock { _allow = newValue } } }
    var pidFile: URL { get { lock.withLock { _pid } } set { lock.withLock { _pid = newValue } } }
}

/// Launch at login via SMAppService.mainApp; the status shown is always the real one.
@MainActor @Observable
final class LoginItemController {
    private(set) var status: LoginItemStatus = .notRegistered
    @ObservationIgnored private let live: Bool
    init(live: Bool) { self.live = live; reload() }

    var ui: LoginItemUI { LoginItemUI.make(status) }

    func reload() {
        guard live else { return }
        switch SMAppService.mainApp.status {
        case .enabled: status = .enabled
        case .requiresApproval: status = .requiresApproval
        case .notRegistered: status = .notRegistered
        case .notFound: status = .notFound
        @unknown default: status = .notRegistered
        }
    }

    /// Returns an error message for a toast, or nil.
    func set(_ on: Bool) -> String? {
        guard live else { return nil }
        var failed = false
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { failed = true }
        reload()
        return failed ? LoginItemUI.errorToast : nil
    }
}
