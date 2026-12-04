import Foundation

// MARK: Launch at login

public enum LoginItemStatus: Sendable, Equatable { case notRegistered, enabled, requiresApproval, notFound }

public struct LoginItemUI: Sendable, Equatable {
    public let isOn: Bool
    public let hint: String?
    public static let approvalHint = "Approve in System Settings > Login Items"
    public static let errorToast = "Couldn't change login item"
    public static func make(_ s: LoginItemStatus) -> LoginItemUI {
        switch s {
        case .enabled: LoginItemUI(isOn: true, hint: nil)
        case .requiresApproval: LoginItemUI(isOn: true, hint: approvalHint)
        case .notRegistered, .notFound: LoginItemUI(isOn: false, hint: nil)
        }
    }
}

// MARK: Status item click, accessibility text, About

public enum StatusClick {
    public enum Action: Equatable { case toggle, menu }
    public static func action(isRightMouseUp: Bool, isLeftMouseUp: Bool, control: Bool) -> Action {
        if isRightMouseUp || (isLeftMouseUp && control) { return .menu }
        return .toggle
    }
}

public enum StatusAccessibility {
    public static let label = "Sarathi Pulse"
    /// `plan` is "9% of week" on the subscription; `fallback` marks the API-key fallback.
    public static func value(word: String, spend: String?, hermesFound: Bool, plan: String? = nil, fallback: Bool = false) -> String {
        guard hermesFound else { return "Hermes not found" }
        if let plan { return "\(word), plan usage \(plan)" }
        let head = fallback ? "\(word), on API key" : word
        return spend.map { "\(head), spend today \($0)" } ?? head
    }
    public static let confirmAnnouncement = "Confirm restart, press again within 3 seconds"
    public static let restartHint = "Requires a mouse click to confirm; not available with the keyboard."
    public static func hairlineWidth(scale: CGFloat, increasedContrast: Bool) -> CGFloat { increasedContrast ? 1.5 : 1 / max(scale, 1) }
}

public enum AboutInfo {
    public static let version = "1.2.0"
    public static let build = "1"
    public static let credits = "An unofficial, read-only companion for Hermes Agent. It never reads message text and makes no network requests. Architecture by Sarathi, built and reviewed with Claude Code. MIT licence. github.com/AnubhavG1999/sarathi-pulse"
    public static let hermesURL = "https://hermes-agent.nousresearch.com"
    public static let notFoundTitle = "Hermes not found"
    public static let notFoundBody = "Sarathi Pulse reads a Hermes Agent folder (state.db). Choose yours, or install Hermes Agent first."
}
