import Foundation

public enum Fmt {
    public static func past(_ date: Date, now: Date) -> String {
        let s = max(0, now.timeIntervalSince(date))
        switch s {
        case ..<10: return "just now"
        case ..<60: return "\(Int(s))s ago"
        case ..<3600: return "\(Int(s / 60))m ago"
        case ..<86400:
            let h = Int(s / 3600), m = Int(s.truncatingRemainder(dividingBy: 3600) / 60)
            return m == 0 ? "\(h)h ago" : "\(h)h \(m)m ago"
        default: return "\(Int(s / 86400))d ago"
        }
    }

    public static func future(_ date: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let s = date.timeIntervalSince(now)
        if s < 60 { return "in <1m" }
        let hm = { (x: TimeInterval) -> String in
            let h = Int(x / 3600), m = Int(x.truncatingRemainder(dividingBy: 3600) / 60)
            return h == 0 ? "in \(m)m" : (m == 0 ? "in \(h)h" : "in \(h)h \(m)m")
        }
        if s <= 12 * 3600 { return hm(s) }
        let dayDelta = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        let timeStyle = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            .hour(.twoDigits(amPM: .abbreviated)).minute(.twoDigits)
        let time = date.formatted(timeStyle)
        if dayDelta == 1 { return "tomorrow \(time)" }
        if dayDelta == 0 { return hm(s) }
        let wd = date.formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).weekday(.abbreviated))
        return "\(wd) \(time)"
    }

    /// "HH:mm" for today, "MMM d HH:mm" otherwise (fixed 24 h format, en_US_POSIX).
    public static func started(_ d: Date, now: Date, calendar: Calendar = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = calendar; f.timeZone = calendar.timeZone
        f.dateFormat = calendar.isDate(d, inSameDayAs: now) ? "HH:mm" : "MMM d HH:mm"
        return f.string(from: d)
    }

    public static func elapsed(_ t: TimeInterval) -> String {
        let s = Int(max(0, t))
        switch s {
        case ..<60: return "\(s)s"
        case ..<3600: return "\(s / 60)m \(s % 60)s"
        case ..<86400: return "\(s / 3600)h " + String(format: "%02d", (s % 3600) / 60) + "m"
        default: return "\(s / 86400)d \((s % 86400) / 3600)h"
        }
    }

    /// Elapsed split for rendering: `rolling` changes at most once a minute, `seconds` changes every second
    /// (empty when seconds are not shown). `rolling + seconds == elapsed(t)`.
    public static func elapsedParts(_ t: TimeInterval) -> (rolling: String, seconds: String) {
        let s = Int(max(0, t))
        switch s {
        case ..<60: return ("", "\(s)s")
        case ..<3600: return ("\(s / 60)m ", "\(s % 60)s")
        default: return (elapsed(t), "")
        }
    }

    public static func money(_ v: Double) -> String {
        guard v.isFinite, v > 0 else { return "$0.00" }
        if v < 0.01 { return "<$0.01" }
        if v >= 100 { return "$\(Int(v.rounded()))" }
        return String(format: "$%.2f", v)
    }

    public static func tokens(_ v: Double) -> String {
        guard v.isFinite, v > 0 else { return "0" }
        if v < 1000 { return "\(Int(v))" }
        if v < 999_500 { let k = v / 1000; return k < 10 ? String(format: "%.1fk", k) : String(format: "%.0fk", k) }
        let m = v / 1e6
        return m < 10 ? String(format: "%.1fM", m) : String(format: "%.0fM", m)
    }
}
