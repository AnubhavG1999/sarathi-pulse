import Foundation

/// Decides whether number rollers animate. Each animated frame re-lays-out the hosting window and re-composites the glass,
/// so rolling is limited to the first `window` seconds after the panel opens.
public enum RollPolicy {
    public static let window: TimeInterval = 90

    public static func shouldRoll(openedAt: Date?, now: Date, reduceMotion: Bool) -> Bool {
        guard !reduceMotion, let openedAt else { return false }
        let age = now.timeIntervalSince(openedAt)
        return age >= 0 && age < window
    }
}
