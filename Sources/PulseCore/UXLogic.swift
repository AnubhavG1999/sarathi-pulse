import Foundation

/// Which panel sections are collapsed. Unknown ids are dropped; the encoding is sorted and deduplicated.
public struct CollapseSet: Equatable, Sendable {
    public static let knownIDs: Set<String> = ["helpers", "comingUp", "health", "spend", "plan"]
    public static let defaultsKey = "collapsedSections"
    private var ids: Set<String>

    public init(_ encoded: [String] = []) { ids = Set(encoded).intersection(Self.knownIDs) }
    public func isCollapsed(_ id: String) -> Bool { ids.contains(id) }
    public mutating func toggle(_ id: String) {
        guard Self.knownIDs.contains(id) else { return }
        if !ids.insert(id).inserted { ids.remove(id) }
    }
    public var encoded: [String] { ids.sorted() }

    public static func load(from defaults: UserDefaults) -> CollapseSet { CollapseSet(defaults.stringArray(forKey: defaultsKey) ?? []) }
    /// Writes only when `persist` is true (preview/QA runs never write).
    public func save(to defaults: UserDefaults, persist: Bool) { if persist { defaults.set(encoded, forKey: Self.defaultsKey) } }
}

/// "Copied" toast visibility as a pure function of time. Showing again restarts the timer.
public struct ToastTimer: Sendable, Equatable {
    public static let duration: TimeInterval = 1.2
    private var shownAt: TimeInterval?
    public init() {}
    public mutating func show(at t: TimeInterval) { shownAt = t }
    public func isVisible(at t: TimeInterval) -> Bool { shownAt.map { t >= $0 && t - $0 < Self.duration } ?? false }
}

/// Only one details drawer is open at a time.
public struct DrawerState: Sendable, Equatable {
    public private(set) var open: String?
    public init(open: String? = nil) { self.open = open }
    public mutating func toggle(_ id: String) { open = (open == id) ? nil : id }
    public mutating func close() { open = nil }
}

extension RightNowKind {
    /// Human label for the details drawer's "Source" row.
    public var sourceLabel: String {
        switch self {
        case .pulse: "Pulse note"
        case .session: "Live session"
        case .build: "Claude Code build"
        case .cron: "Scheduled job"
        case .helpers: "Helpers"
        case .stalePulse: "Pulse note (stale)"
        case .auto: "Companion plugin"
        case .idle: "None"
        }
    }
}

/// QA-only render flags (`--force-hover`, `--collapse`, ...). Parsing is pure so it can be tested.
public struct PreviewFlags: Sendable, Equatable {
    public var forceHover: String?
    public var forcePressed: String?
    public var forceFocus: String?
    public var collapse: [String] = []
    public var drawer: String?
    public var toast = false
    public var restartPhase: String?
    /// `--hide-budget`: render with "Show daily budget" off. `--budget N`: render with that daily budget.
    public var hideBudget = false
    public var budget: Double?
    /// `--backdrop light|dark|photo`: preview-only test wallpaper behind the panel.
    public var backdrop: PreviewBackdrop?
    /// `--partial on|off|open`: force the partial-spend info glyph on / off / on with its note open.
    public var partial: String?
    /// `--seed-history <path>`: a spend history (v3 `SpendLedgerState` JSON) to seed the preview's in-memory ledger with.
    public var seedHistory: String?
    /// `--settings`: render with the Settings drawer open.
    public var settings = false
    public init() {}

    public static let restartPhases: Set<String> = ["confirming", "restarting", "success", "failure"]

    public static func parse(_ args: [String]) -> PreviewFlags {
        var f = PreviewFlags()
        func value(_ flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count, !args[i + 1].hasPrefix("--") else { return nil }
            return args[i + 1]
        }
        f.forceHover = value("--force-hover")
        f.forcePressed = value("--force-pressed")
        f.forceFocus = value("--force-focus")
        f.collapse = CollapseSet((value("--collapse") ?? "").split(separator: ",").map(String.init)).encoded
        f.drawer = value("--drawer")
        f.toast = args.contains("--toast")
        f.hideBudget = args.contains("--hide-budget")
        f.budget = value("--budget").flatMap(Double.init).flatMap { $0 > 0 ? $0 : nil }
        f.backdrop = value("--backdrop").flatMap(PreviewBackdrop.init(rawValue:))
        f.partial = value("--partial").flatMap { ["on", "off", "open"].contains($0) ? $0 : nil }
        f.restartPhase = value("--restart-phase").flatMap { restartPhases.contains($0) ? $0 : nil }
        f.seedHistory = value("--seed-history")
        f.settings = args.contains("--settings")
        return f
    }
}

// MARK: companion plugin: notes/pulse_auto.json

public struct AutoPulse: Sendable, Equatable {
    public enum Kind: String, Sendable { case tool, thinking, idle }
    public static let freshWindow: TimeInterval = 600
    public var kind: Kind
    /// Sanitized: a plain label, or "Working" when the file's label was not plain.
    public var label: String
    public var tool: String?
    public var since: Date?
    public var updatedAt: Date
    public var sessions: Int
    public var fresh: Bool
    /// Fresh and actually doing something.
    public var isActive: Bool { fresh && kind != .idle }
    public var extraSessions: Int { max(0, sessions - 1) }
}

public enum AutoPulseSanitizer {
    /// nil for empty input; the trimmed label when it is only letters, spaces, colon, hyphen (<= 40 chars); otherwise "Working".
    public static func label(_ raw: String?) -> String? {
        guard let t = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t.range(of: #"^[\p{L} :-]{1,40}$"#, options: .regularExpression) != nil ? t : "Working"
    }
}

/// Missing / garbled / unknown-state files, and files with `updated_at` more than `maxFutureSkew` in the future,
/// return nil. Stale files return a value with `fresh == false`.
public func readAutoPulse(_ url: URL, now: Date) -> AutoPulse? {
    guard case .ok(let obj) = loadJSONFile(url), let d = obj as? JSONDict,
          let k = d.str(for: ["state"]).flatMap({ AutoPulse.Kind(rawValue: $0.lowercased()) }),
          let updated = d.date(for: ["updated_at"]) else { return nil }
    let age = now.timeIntervalSince(updated)
    guard age >= -maxFutureSkew else { return nil }
    let label = AutoPulseSanitizer.label(d.str(for: ["label"])) ?? (k == .thinking ? "Thinking" : "Working")
    let tool = AutoPulseSanitizer.label(d.str(for: ["tool"]))
    let sessions = Int(min(99, max(0, d.num(for: ["sessions"]) ?? 1)))
    return AutoPulse(kind: k, label: label, tool: tool, since: d.date(for: ["since"]), updatedAt: updated,
                     sessions: sessions, fresh: age <= AutoPulse.freshWindow)
}
