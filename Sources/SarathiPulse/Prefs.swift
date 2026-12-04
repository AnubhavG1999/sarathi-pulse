import Foundation
import Observation
import PulseCore

/// UserDefaults-backed preferences. The app's only persistent write.
@MainActor @Observable
final class Prefs {
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let persist: Bool

    var dailyBudget: Double { didSet { save(dailyBudget, "dailyBudget") } }
    var hermesPath: String { didSet { save(hermesPath, "hermesPath") } }
    /// Custom Hermes folder (empty = automatic).
    var hermesFolder: String { didSet { save(hermesFolder, "hermesFolder") } }
    var showSpendInMenuBar: Bool { didSet { save(showSpendInMenuBar, "showSpendInMenuBar") } }
    var showDailyBudget: Bool { didSet { save(showDailyBudget, "showDailyBudget") } }
    var animateIcon: Bool { didSet { save(animateIcon, "animateIcon") } }
    var gatewayPatterns: [String] { didSet { save(gatewayPatterns, "gatewayPatterns") } }
    /// Set the first time a fresh `notes/pulse_billing.json` is read (changes the menu bar toggle's title). Never set in previews.
    var billingSeen: Bool { didSet { if billingSeen != oldValue { save(billingSeen, "billingSeen") } } }
    /// Collapsed panel sections (key `collapsedSections`).
    var collapse: CollapseSet { didSet { collapse.save(to: defaults, persist: persist) } }
    var collapsedSections: [String] { collapse.encoded }

    init(defaults: UserDefaults = .standard, persist: Bool = true) {
        self.defaults = defaults; self.persist = persist
        let b = defaults.object(forKey: "dailyBudget") as? Double
        dailyBudget = (b ?? 8) > 0 ? (b ?? 8) : 8
        hermesPath = defaults.string(forKey: "hermesPath") ?? ""
        hermesFolder = defaults.string(forKey: "hermesFolder") ?? ""
        showSpendInMenuBar = defaults.object(forKey: "showSpendInMenuBar") as? Bool ?? true
        showDailyBudget = defaults.object(forKey: "showDailyBudget") as? Bool ?? true
        animateIcon = defaults.object(forKey: "animateIcon") as? Bool ?? true
        gatewayPatterns = defaults.stringArray(forKey: "gatewayPatterns") ?? []
        billingSeen = defaults.object(forKey: "billingSeen") as? Bool ?? false
        collapse = persist ? CollapseSet.load(from: defaults) : CollapseSet()
    }

    private func save(_ v: Any, _ key: String) { if persist { defaults.set(v, forKey: key) } }


    var budgetText: String { SpendPresentation.budgetText(dailyBudget) }
}
