import Foundation

// MARK: Keyboard focus model (pure)

/// Which control shows the keyboard focus ring. The ring is shown for exactly one control, and only after real keyboard
/// navigation (Tab / arrow keys). Opening the panel and any mouse activity clear it. Never derived from the
/// environment's inherited focus value.
public struct KeyboardFocusModel: Equatable, Sendable {
    public private(set) var focusedID: String?
    public init() {}

    /// Panel opened (or closed): no ring anywhere.
    public mutating func reset() { focusedID = nil }
    /// Mouse moved over a control, or a click: the keyboard ring goes away.
    public mutating func mouseActivity() { focusedID = nil }

    /// Tab / Shift-Tab: first control (or last, reversed) when nothing is focused, otherwise next/previous, wrapping.
    public mutating func tab(order: [String], reverse: Bool = false) { move(order: order, forward: !reverse) }
    /// Down/Right arrow = forward, Up/Left arrow = backward; does not wrap.
    public mutating func arrow(order: [String], forward: Bool) { move(order: order, forward: forward, wrap: false) }

    private mutating func move(order: [String], forward: Bool, wrap: Bool = true) {
        guard !order.isEmpty else { focusedID = nil; return }
        guard let cur = focusedID, let i = order.firstIndex(of: cur) else { focusedID = forward ? order.first : order.last; return }
        let n = forward ? i + 1 : i - 1
        if order.indices.contains(n) { focusedID = order[n] } else if wrap { focusedID = forward ? order.first : order.last }
    }
}

public enum HealthText {
    public static let watchersTooltip = "Short-interval jobs (usage guard, escalation watch, cost watch). OK = last run finished without errors. Daily jobs and one-time reminders are not counted."
    public static let lockedTooltip = "People currently blocked from messaging Sarathi (the allowlist)."
    public static let spendTooltip = "Fresh = new input tokens not served from cache. Out = tokens written. Cached = conversation history re-read from cache (cheap per token, but it adds up)."
    public static let memoryTooltip = "How many times the memory plugin attached notes to a message today, and how many lookups it refused."
    public static func memory(recalls: Int, blocked: Int) -> String { "Memory recalls \(recalls) · Blocked \(blocked) today" }
    public static func locked(_ n: Int) -> String { "\(n) chats locked" }
}

/// Spend line shown in the panel and copied to the clipboard.
public func spendLineText(today: String, input: String, output: String, cache: String) -> String {
    "Today \(today) · Fresh \(input) · Out \(output) · Cached \(cache)"
}

// MARK: Hermes desktop app

public enum HermesApp {
    public static let bundleID = "com.nousresearch.hermes"
    public static let notFoundMessage = "Hermes desktop app not found"
    public static let tooltip = "Open the Hermes desktop app"

    /// Order: Launch Services lookup by bundle identifier, then the source-build path under the Hermes root, which is
    /// used only when the root is exactly `$HOME/.hermes` and the path is a real `.app` package (not a symlink).
    /// The URL is only ever opened, never executed with arguments.
    public static func resolve(bundleLookup: () -> URL?, root: URL, home: String = NSHomeDirectory(),
                               env: [String: String] = ProcessInfo.processInfo.environment,
                               excludedFolders: [String] = [],
                               isRealPackage: (URL) -> Bool = { FolderChecks.isRealAppPackage($0) }) -> URL? {
        // A Launch Services hit inside the chosen folder or HERMES_HOME is never opened.
        if let u = bundleLookup(), !excludedFolders.contains(where: { !$0.isEmpty && HermesBinary.inside(u.path, $0) }) { return u }
        guard LauncherPolicy.useRealLauncher(rootOverride: nil, env: env, home: home, resolvedRoot: root.path) else { return nil }
        let p = root.appendingPathComponent("hermes-agent/apps/desktop/release/mac-arm64/Hermes.app")
        return isRealPackage(p) ? p : nil
    }
}
