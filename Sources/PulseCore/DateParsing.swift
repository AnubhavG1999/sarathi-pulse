import Foundation

/// Epoch seconds/ms, ISO8601 variants (Z, offsets, fractional, Python microseconds), naive local time.
public func parseFlexibleDate(_ value: Any?, timeZone: TimeZone = .current) -> Date? {
    guard let value else { return nil }
    if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return dateFromEpoch(n.doubleValue) }
    guard var s = (value as? String)?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
    if let d = Double(s) { return dateFromEpoch(d) }
    if let r = s.range(of: " "), s[s.startIndex..<r.lowerBound].contains("-") { s.replaceSubrange(r, with: "T") }
    if let d = isoParse(s) { return d }
    let stripped = s.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
    if stripped != s, let d = isoParse(stripped) { return d }
    return parseNaive(stripped, timeZone: timeZone)
}

public func dateFromEpoch(_ v: Double) -> Date? {
    guard v.isFinite, v > 0 else { return nil }
    return Date(timeIntervalSince1970: v > 1e12 ? v / 1000 : v)
}

private func isoParse(_ s: String) -> Date? {
    if let d = try? Date(s, strategy: Date.ISO8601FormatStyle()) { return d }
    if let d = try? Date(s, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) { return d }
    if let d = try? Date(s, strategy: Date.ISO8601FormatStyle().timeZoneSeparator(.colon)) { return d }
    if let d = try? Date(s, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true).timeZoneSeparator(.colon)) { return d }
    return nil
}

/// "2026-01-02T03:04:05" or "2026-01-02" with no offset: interpreted in `timeZone`.
private func parseNaive(_ s: String, timeZone: TimeZone) -> Date? {
    let parts = s.split(separator: "T", maxSplits: 1).map(String.init)
    let d = parts[0].split(separator: "-").compactMap { Int($0) }
    guard d.count == 3 else { return nil }
    guard (1...12).contains(d[1]), (1...31).contains(d[2]) else { return nil }
    var c = DateComponents(timeZone: timeZone, year: d[0], month: d[1], day: d[2])
    if parts.count == 2 {
        guard !parts[1].contains("+"), !parts[1].contains("Z"), !parts[1].dropFirst().contains("-") else { return nil }
        let t = parts[1].split(separator: ":").compactMap { Int($0) }
        guard t.count >= 2 else { return nil }
        let sec = t.count > 2 ? t[2] : 0
        guard (0..<24).contains(t[0]), (0..<60).contains(t[1]), (0..<60).contains(sec) else { return nil }
        c.hour = t[0]; c.minute = t[1]; c.second = sec
    }
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = timeZone
    return cal.date(from: c)
}
