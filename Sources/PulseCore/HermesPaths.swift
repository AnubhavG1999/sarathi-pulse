import Foundation

public struct HermesPaths: Sendable {
    public let root: URL
    public init(root: URL) { self.root = root }

    /// `HERMES_ROOT` env override, else `$HOME/.hermes`.
    public static func resolve(override: String? = nil) -> HermesPaths {
        if let o = override ?? ProcessInfo.processInfo.environment["HERMES_ROOT"], !o.isEmpty {
            return HermesPaths(root: URL(fileURLWithPath: (o as NSString).expandingTildeInPath).standardizedFileURL)
        }
        return HermesPaths(root: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".hermes"))
    }

    public var stateDB: URL { root.appendingPathComponent("state.db") }
    public var cronJobs: URL { root.appendingPathComponent("cron/jobs.json") }
    public var processes: URL { root.appendingPathComponent("processes.json") }
    public var pulseNote: URL { root.appendingPathComponent("notes/pulse.json") }
    public var pulseAuto: URL { root.appendingPathComponent("notes/pulse_auto.json") }
    public var graphLog: URL { root.appendingPathComponent("logs/sarathi-graph.log") }
    public var locked: URL { root.appendingPathComponent("notes/locked.json") }
    /// Optional billing-mode status file written on the Hermes side (read only).
    public var billing: URL { root.appendingPathComponent("notes/pulse_billing.json") }
    public var logsDir: URL { root.appendingPathComponent("logs") }
    public var gatewayPid: URL { root.appendingPathComponent("gateway.pid") }
    public var exists: Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: root.path, isDirectory: &isDir) && isDir.boolValue
    }
}
