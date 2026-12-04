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

public enum SavedFolder {
    public static let invalidMessage = "Saved Hermes folder not found, using the default"
    /// True when a folder is saved but is no longer a valid Hermes folder.
    public static func isStale(saved: String?, isValid: (String) -> Bool = HermesHomeResolver.defaultIsValid) -> Bool {
        guard let s = saved, !s.isEmpty else { return false }
        return !isValid(URL(fileURLWithPath: (s as NSString).expandingTildeInPath).standardizedFileURL.path)
    }
}

// MARK: Per-folder spend history files

extension SpendHistoryStore {
    public static func url(forRoot root: URL, home: String = NSHomeDirectory()) -> URL {
        defaultURL.deletingLastPathComponent().appendingPathComponent(HermesHomeResolver.historyFileName(root: root, home: home))
    }

    /// Best effort, never throws: removes `spend-<hash>.json` files (not the legacy `spend.json`, not `keeping`) last
    /// modified more than `days` days ago.
    public static func prune(directory: URL, keeping: URL, now: Date = Date(), days: Int = 30) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey]) else { return }
        let cutoff = now.addingTimeInterval(-Double(days) * 86400)
        for u in items {
            let n = u.lastPathComponent
            guard n.hasPrefix("spend-"), n.hasSuffix(".json"), u.standardizedFileURL != keeping.standardizedFileURL else { continue }
            guard let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]), v.isRegularFile == true,
                  let m = v.contentModificationDate, m < cutoff else { continue }
            try? fm.removeItem(at: u)
        }
    }
}
