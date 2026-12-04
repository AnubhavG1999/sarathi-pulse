import Foundation

// MARK: Folder checks and launch safety (Logs, Hermes app, restart launcher)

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

// MARK: Restart launcher guard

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
