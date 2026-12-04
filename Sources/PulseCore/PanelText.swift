import Foundation

// MARK: Panel text (Health and Spend rows)

public enum HealthText {
    public static let watchersTooltip = "Short-interval background jobs (schedules starting with \"every\"). OK means the last run finished without errors. Daily jobs and one-time reminders are not counted."
    public static let lockedTooltip = "Chats currently locked or blocked, as listed in notes/locked.json."
    public static let spendTooltip = "Fresh = new input tokens not served from cache. Out = tokens written. Cached = conversation history re-read from cache (cheap per token, but it adds up)."
    /// On the API key the dollar figure is API-key spend only, but the token counts are all of today's tokens.
    public static let spendTooltipAPIOnly = "Today = API-key spend only. Token counts are all tokens today, subscription turns included. " + spendTooltip
    public static let memoryTooltip = "From logs/sarathi-graph.log: how many times a memory plugin attached recalled notes to a message today, and how many recalls it refused."
    public static func memory(recalls: Int, blocked: Int) -> String { "Memory recalls \(recalls) · Blocked \(blocked) today" }
    public static func locked(_ n: Int) -> String { "\(n) chats locked" }
}

/// Spend line shown in the panel and copied to the clipboard.
public func spendLineText(today: String, input: String, output: String, cache: String) -> String {
    "Today \(today) · Fresh \(input) · Out \(output) · Cached \(cache)"
}

/// Text of the info glyph next to the spend line; nil once a full day has been observed.
public enum PartialNote {
    public static func text(partialSince: Date?, calendar: Calendar = .current, locale: Locale = .current) -> String? {
        guard let p = partialSince else { return nil }
        let f = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).hour().minute()
        return "Counted since \(p.formatted(f)), when the app started watching. Totals are complete from the next midnight."
    }
}
