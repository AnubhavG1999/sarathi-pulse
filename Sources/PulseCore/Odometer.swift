import Foundation

/// Pure helpers for the Core Animation odometer (seconds digits).
public enum OdometerLogic {
    /// Split "59s" into digit characters and the trailing suffix ("s").
    public static func split(_ text: String) -> (digits: [Character], suffix: String) {
        let d = text.prefix { $0.isNumber }
        return (Array(d), String(text.dropFirst(d.count)))
    }

    /// Digit positions (index into the NEW digits) that must animate. Empty when the digit COUNT changes
    /// (instant swap) or nothing changed. Digits are compared position by position.
    public static func changedPositions(old: [Character], new: [Character]) -> [Int] {
        guard old.count == new.count else { return [] }
        return new.indices.filter { old[$0] != new[$0] }
    }

    /// Exact width: digit slots at the monospaced digit advance plus the suffix width.
    public static func width(digitCount: Int, digitAdvance: Double, suffixWidth: Double) -> Double {
        Double(digitCount) * digitAdvance + suffixWidth
    }

    /// Splits the rolling piece ("12m ") into visible text ("12m") and whether a fixed space-width gap follows.
    public static func splitGap(_ rolling: String) -> (text: String, gap: Bool) {
        guard rolling.hasSuffix(" ") else { return (rolling, false) }
        return (String(rolling.dropLast()), true)
    }
}
