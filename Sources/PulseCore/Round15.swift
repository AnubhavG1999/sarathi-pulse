import Foundation

// MARK: Round 15: pre-release security hardening (pure parts)

public enum FolderChecks {
    private static func values(_ url: URL) -> URLResourceValues? {
        // Read on the UNRESOLVED url: a symlink reports isSymbolicLink and is never followed.
        try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey])
    }

    /// Exists, is a directory, is not a symlink and is not a package (so it can only be shown, never launched).
    public static func isPlainDirectory(_ url: URL) -> Bool {
        guard let v = values(url) else { return false }
        return v.isSymbolicLink != true && v.isDirectory == true && v.isPackage != true
    }

    /// A real `.app` package directory, not a symlink.
    public static func isRealAppPackage(_ url: URL) -> Bool {
        guard url.pathExtension == "app", let v = values(url) else { return false }
        return v.isSymbolicLink != true && v.isDirectory == true
    }
}

public enum LogsFolder {
    public static let unavailableMessage = "Logs folder not available"
}

public enum SavedFolder {
    public static let invalidMessage = "Saved Hermes folder not found, using the default"
    /// True when a folder is saved but is no longer a valid Hermes folder.
    public static func isStale(saved: String?, isValid: (String) -> Bool = HermesHomeResolver.defaultIsValid) -> Bool {
        guard let s = saved, !s.isEmpty else { return false }
        return !isValid(URL(fileURLWithPath: (s as NSString).expandingTildeInPath).standardizedFileURL.path)
    }
}

/// Runs the real launcher only for a real binary path and only while the decision made at the start of the attempt
/// still holds (`allowReal` is deliberately read at both decision points: binary resolution and launch);
/// a `/dry-run/` path is never executed. It succeeds only for `--root` QA runs (`dryRunSucceeds`); otherwise it
/// fails fast with exit 1 so the user does not wait for the gateway.
public struct GuardedLauncher: ProcessLauncher {
    let allowReal: @Sendable () -> Bool
    let dryRunSucceeds: Bool
    let real: ProcessLauncher
    public init(allowReal: @escaping @Sendable () -> Bool, dryRunSucceeds: Bool = false, real: ProcessLauncher = SystemLauncher()) {
        self.allowReal = allowReal; self.dryRunSucceeds = dryRunSucceeds; self.real = real
    }
    public func run(_ spec: LaunchSpec) async -> LaunchResult {
        if spec.executable.contains("/dry-run/") { return LaunchResult(exitCode: dryRunSucceeds ? 0 : 1) }
        guard allowReal() else { return LaunchResult(exitCode: 1) }
        return await real.run(spec)
    }
}

extension SpendHistoryStore {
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
