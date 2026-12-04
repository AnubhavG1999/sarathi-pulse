import Foundation

// MARK: Hermes home resolution

public enum HermesHomeSource: Sendable, Equatable { case argument, saved, environment, standard }

public struct ResolvedHome: Sendable, Equatable {
    public let root: URL
    public let source: HermesHomeSource
    /// A directory containing `state.db`.
    public let isValid: Bool
}

public enum HermesHomeResolver {
    public static func defaultIsValid(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { return false }
        return FileManager.default.fileExists(atPath: (path as NSString).appendingPathComponent("state.db"))
    }

    private static func url(_ p: String) -> URL { URL(fileURLWithPath: (p as NSString).expandingTildeInPath).standardizedFileURL }

    /// `--root` (QA only, never validated) > saved folder (if valid) > `$HERMES_HOME` (if valid) > `~/.hermes`.
    public static func resolve(rootArg: String?, saved: String?, env: [String: String], home: String,
                               isValid: (String) -> Bool = defaultIsValid) -> ResolvedHome {
        if let a = rootArg, !a.isEmpty { let u = url(a); return ResolvedHome(root: u, source: .argument, isValid: isValid(u.path)) }
        if let s = saved, !s.isEmpty { let u = url(s); if isValid(u.path) { return ResolvedHome(root: u, source: .saved, isValid: true) } }
        if let e = env["HERMES_HOME"], !e.isEmpty { let u = url(e); if isValid(u.path) { return ResolvedHome(root: u, source: .environment, isValid: true) } }
        let std = URL(fileURLWithPath: home).appendingPathComponent(".hermes").standardizedFileURL
        return ResolvedHome(root: std, source: .standard, isValid: isValid(std.path))
    }

    /// The restart pill is shown for `~/.hermes` (and for the QA `--root` fixtures, which use a dry-run launcher); never for a custom folder.
    public static func restartVisible(_ h: ResolvedHome, home: String) -> Bool {
        if h.source == .argument { return true }
        return h.root.path == URL(fileURLWithPath: home).appendingPathComponent(".hermes").standardizedFileURL.path
    }

    /// Spend history file per folder: the legacy `spend.json` for `~/.hermes`, `spend-<fnv1a hash of the path>.json` otherwise.
    public static func historyFileName(root: URL, home: String) -> String {
        let std = URL(fileURLWithPath: home).appendingPathComponent(".hermes").standardizedFileURL.path
        if root.standardizedFileURL.path == std { return "spend.json" }
        var h: UInt64 = 0xcbf29ce484222325
        for b in root.standardizedFileURL.path.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return "spend-" + String(h, radix: 16) + ".json"
    }
}

extension SpendHistoryStore {
    public static func url(forRoot root: URL, home: String = NSHomeDirectory()) -> URL {
        defaultURL.deletingLastPathComponent().appendingPathComponent(HermesHomeResolver.historyFileName(root: root, home: home))
    }
}

// MARK: Launch at login

public enum LoginItemStatus: Sendable, Equatable { case notRegistered, enabled, requiresApproval, notFound }

public struct LoginItemUI: Sendable, Equatable {
    public let isOn: Bool
    public let hint: String?
    public static let approvalHint = "Approve in System Settings > Login Items"
    public static let errorToast = "Couldn't change login item"
    public static func make(_ s: LoginItemStatus) -> LoginItemUI {
        switch s {
        case .enabled: LoginItemUI(isOn: true, hint: nil)
        case .requiresApproval: LoginItemUI(isOn: true, hint: approvalHint)
        case .notRegistered, .notFound: LoginItemUI(isOn: false, hint: nil)
        }
    }
}

// MARK: Status item click, accessibility text, About

public enum StatusClick {
    public enum Action: Equatable { case toggle, menu }
    public static func action(isRightMouseUp: Bool, isLeftMouseUp: Bool, control: Bool) -> Action {
        if isRightMouseUp || (isLeftMouseUp && control) { return .menu }
        return .toggle
    }
}

public enum StatusAccessibility {
    public static let label = "Sarathi Pulse"
    public static func value(word: String, spend: String?, hermesFound: Bool) -> String {
        guard hermesFound else { return "Hermes not found" }
        return spend.map { "\(word), spend today \($0)" } ?? word
    }
    public static let confirmAnnouncement = "Confirm restart, press again within 3 seconds"
    public static let restartHint = "Requires a mouse click to confirm; not available with the keyboard."
    public static func hairlineWidth(scale: CGFloat, increasedContrast: Bool) -> CGFloat { increasedContrast ? 1.5 : 1 / max(scale, 1) }
}

public enum AboutInfo {
    public static let version = "1.0.0"
    public static let build = "1"
    public static let credits = "An unofficial, read-only companion for Hermes Agent. It never reads message text and makes no network requests. Architecture by Sarathi, built and reviewed with Claude Code. MIT licence. github.com/AnubhavG1999/sarathi-pulse"
    public static let hermesURL = "https://hermes-agent.nousresearch.com"
    public static let notFoundTitle = "Hermes not found"
    public static let notFoundBody = "Sarathi Pulse reads a Hermes Agent folder (state.db). Choose yours, or install Hermes Agent first."
}
