import Foundation

public enum Sanitizer {
    /// First line, trimmed, whitespace collapsed, truncated with an ellipsis.
    public static func safeLine(_ s: String, max: Int) -> String {
        let first = s.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let collapsed = first.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ")
        guard max > 0, collapsed.count > max else { return max > 0 ? collapsed : "" }
        return String(collapsed.prefix(max - 1)) + "…"
    }

    static let knownTools: Set<String> = ["terminal", "web_search", "web_extract", "read_file", "write_file", "patch", "search_files",
                                          "execute_code", "delegate_task", "browser", "vision", "memory", "todo", "cronjob", "send_message"]
    static let knownSources: Set<String> = ["whatsapp", "cron", "subagent", "cli"]

    /// Maps `last_activity_description` to a known tool name (case-insensitive) or "working".
    /// `prefix:rest` shows only the prefix, and only when it is a known tool.
    public static func safeLabel(_ desc: String?) -> ActivityLabel {
        let d = (desc ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if d.isEmpty || d == "starting new turn" { return .thinking }
        let l = d.lowercased()
        if knownTools.contains(l) { return .tool(l) }
        if let i = l.firstIndex(of: ":") {
            let prefix = String(l[..<i])
            if knownTools.contains(prefix) { return .tool(prefix) }
        }
        return .tool("working")
    }

    /// Session source restricted to a known set; anything else is "chat".
    public static func safeSource(_ s: String) -> String {
        let l = s.trimmingCharacters(in: .whitespaces).lowercased()
        return knownSources.contains(l) ? l : "chat"
    }

    /// Human-readable name for a (safe) session source.
    public static func sourceDisplayName(_ s: String) -> String {
        switch safeSource(s) {
        case "whatsapp": return "WhatsApp"
        case "cron": return "Cron"
        case "subagent": return "Helper"
        case "cli": return "CLI"
        default: return "Chat"
        }
    }

    /// Executable basename of a command: leading `KEY=value` tokens skipped, then the first token's last path component.
    public static func basename(_ command: String) -> String {
        let tokens = command.split(whereSeparator: { $0 == " " || $0 == "\t" })
        guard let token = tokens.first(where: { $0.range(of: #"^\w+="#, options: .regularExpression) == nil }) else { return "" }
        return (String(token) as NSString).lastPathComponent
    }

    static let shells: Set<String> = ["sh", "bash", "zsh", "dash", "fish", "ksh", "tcsh", "csh", "-sh", "-bash", "-zsh"]

    /// The command with a leading `cd <path> &&` / `cd <path> ;` (also `(cd ...;` and `{ cd ...;`) removed.
    /// A bare `cd` (or a `cd` with nothing after it) yields "".
    public static func stripLeadingCD(_ command: String) -> String {
        var t = command.trimmingCharacters(in: .whitespaces)
        while t.hasPrefix("(") || t.hasPrefix("{") { t = String(t.dropFirst()).trimmingCharacters(in: .whitespaces) }
        guard t == "cd" || t.hasPrefix("cd ") || t.hasPrefix("cd\t") else { return command.trimmingCharacters(in: .whitespaces) }
        var cut: String.Index?
        for sep in ["&&", ";"] { if let r = t.range(of: sep), cut == nil || r.lowerBound < cut! { cut = r.upperBound } }
        guard let cut else { return "" }
        var rest = String(t[cut...]).trimmingCharacters(in: .whitespaces)
        while rest.hasSuffix(")") || rest.hasSuffix("}") || rest.hasSuffix(";") { rest = String(rest.dropLast()).trimmingCharacters(in: .whitespaces) }
        return stripLeadingCD(rest)
    }

    /// True when, after stripping a leading `cd ... &&`, nothing is left or the executable is a shell.
    /// The `-c` rule is not needed beyond that: `claude -c`, `python3 -c ...` are real programs, and `sh -c` is a shell.
    public static func isShellWrapper(_ command: String) -> Bool {
        let eff = stripLeadingCD(command)
        if eff.isEmpty { return true }
        return shells.contains(basename(eff))
    }

    /// The command to classify and name: the one after any leading `cd`.
    public static func effectiveCommand(_ command: String) -> String { stripLeadingCD(command) }

    /// Simple executable name safe to show, else nil.
    public static func safeProcessName(_ command: String) -> String? {
        let b = basename(command)
        return b.range(of: #"^[A-Za-z0-9][A-Za-z0-9_.+-]{0,39}$"#, options: .regularExpression) != nil ? b : nil
    }

    /// Fixed restart-failure messages only; child stderr is never shown.
    public static func failureMessage(exitCode: Int32?, timedOut: Bool) -> String {
        if timedOut { return "Timed out" }
        if let c = exitCode, c == 127 { return "hermes not found" }
        if let c = exitCode, c != 0 { return "Restart failed (exit \(c))" }
        return "Gateway did not come back"
    }
}

/// Menu bar icon animation: pulses continuously (6 fps (fallback only) from 8 cached frames) for as long as a state is active.
public enum IconAnimatorPolicy {
    public static let frames = 8
    public static let interval: TimeInterval = 1.0 / 6.0
}
