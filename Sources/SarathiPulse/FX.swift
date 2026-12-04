import Foundation
import SwiftUI

/// Debug A/B switches (read once at startup). Default: everything on.
/// Used to bisect CPU cost on a real machine:
///   SARATHI_NOHELP=1        no `.help` tooltips
///   SARATHI_NOHOVER=1       no hover effects
///   SARATHI_NORESIZEANIM=1  no animated panel resize
///   SARATHI_NOODOMETER=1    seconds digits as plain Text (round-19 behaviour), not the Core Animation odometer
enum FX {
    static let noHelp = ProcessInfo.processInfo.environment["SARATHI_NOHELP"] == "1"
    static let noHover = ProcessInfo.processInfo.environment["SARATHI_NOHOVER"] == "1"
    static let noGlass = ProcessInfo.processInfo.environment["SARATHI_NOGLASS"] == "1"
    static let noOnHover = ProcessInfo.processInfo.environment["SARATHI_NOONHOVER"] == "1"
    static let noRoll = ProcessInfo.processInfo.environment["SARATHI_NOROLL"] == "1"
    static let noRipple = ProcessInfo.processInfo.environment["SARATHI_NORIPPLE"] == "1"
    static let noTick = ProcessInfo.processInfo.environment["SARATHI_NOTICK"] == "1"
    static let noOdometer = ProcessInfo.processInfo.environment["SARATHI_NOODOMETER"] == "1"
    static let noResizeAnim = ProcessInfo.processInfo.environment["SARATHI_NORESIZEANIM"] == "1"
}

extension View {
    /// `.help` unless the debug switch disables tooltips.
    @ViewBuilder func tip(_ text: String) -> some View {
        if FX.noHelp { self } else { self.help(text) }
    }
}

extension View {
    /// `.onHover` unless the debug switch removes the tracking entirely.
    @ViewBuilder func hoverIf(_ enabled: Bool, perform: @escaping (Bool) -> Void) -> some View {
        if enabled { self.onHover(perform: perform) } else { self }
    }
}
