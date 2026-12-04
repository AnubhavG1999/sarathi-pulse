import Testing
import Foundation
import CoreGraphics
@testable import PulseCore

private let cal = utcCal()
private func day(_ d: Int, _ h: Int = 12, _ m: Int = 0) -> Date {
    cal.date(from: DateComponents(year: 2026, month: 3, day: d, hour: h, minute: m))!
}
private func tk(_ i: Double, _ o: Double, _ cr: Double = 0, _ cw: Double = 0) -> TokenTotals { TokenTotals(input: i, output: o, cacheRead: cr, cacheWrite: cw) }
private func sc(_ id: String, _ started: Date, _ cost: Double, _ t: TokenTotals) -> SessionCost { SessionCost(id: id, startedAt: started, cost: cost, tokens: t) }
private func step(_ st: SpendLedgerState, _ rows: [SessionCost], _ now: Date) -> SpendLedgerState { SpendLedger.update(st, sessions: rows, now: now, calendar: cal) }
private func spendOf(_ st: SpendLedgerState, _ now: Date) -> Spend { SpendLedger.spend(st, now: now, calendar: cal) }

@Suite struct TokenLedgerTests {
    @Test func sessionStartedTodayCountsFully() {
        let st = step(SpendLedgerState(), [sc("a", day(10, 6), 1.0, tk(100, 50, 30, 20))], day(10, 8))
        let t = spendOf(st, day(10, 8)).todayTokens
        #expect(t.input == 100 && t.output == 50 && t.cacheRead == 30 && t.cacheWrite == 20)
    }

    @Test func oldSessionOnFirstRunIsBaselineThenGrowthCounts() {
        var st = step(SpendLedgerState(), [sc("old", day(8, 10), 5.0, tk(1000, 500))], day(10, 12))
        #expect(spendOf(st, day(10, 12)).todayTokens == TokenTotals())     // pre-existing totals are not today's
        st = step(st, [sc("old", day(8, 10), 5.5, tk(1100, 560, 7))], day(10, 12, 5))
        let t = spendOf(st, day(10, 12, 5)).todayTokens
        #expect(t.input == 100 && t.output == 60 && t.cacheRead == 7)
    }

    @Test func sessionAppearingLaterCountsFully() {
        var st = step(SpendLedgerState(), [sc("a", day(10, 6), 1.0, tk(10, 5))], day(10, 8))
        st = step(st, [sc("a", day(10, 6), 1.0, tk(10, 5)), sc("b", day(10, 9), 2.0, tk(40, 20, 4, 2))], day(10, 9, 5))
        let t = spendOf(st, day(10, 9, 5)).todayTokens
        #expect(t.input == 50 && t.output == 25 && t.cache == 6)
    }

    @Test func midnightSpanningSessionGrowsIntoToday() {
        var st = step(SpendLedgerState(), [sc("wa", day(9, 20), 2.0, tk(100, 100))], day(9, 21))
        st = step(st, [sc("wa", day(9, 20), 2.6, tk(180, 150))], day(10, 0, 5))
        #expect(spendOf(st, day(10, 0, 5)).todayTokens == TokenTotals())
        st = step(st, [sc("wa", day(9, 20), 3.1, tk(200, 170))], day(10, 9))
        let t = spendOf(st, day(10, 9)).todayTokens
        #expect(t.input == 20 && t.output == 20)
    }

    @Test func decreasesAndGarbageAreClamped() {
        var st = step(SpendLedgerState(), [sc("a", day(10, 6), 1.0, tk(100, 100))], day(10, 8))
        st = step(st, [sc("a", day(10, 6), 1.0, tk(40, .nan))], day(10, 8, 5))
        let t = spendOf(st, day(10, 8, 5)).todayTokens
        #expect(t.input == 100 && t.output == 100)
    }

    @Test func v1FileMigratesGracefully() throws {
        let v1 = """
        {"version":1,"dayKey":"2026-03-10","baselineTotal":1,"lastTotal":3,"lastSampleAt":\(day(10, 8).timeIntervalSince1970),
         "sessions":{"abc":{"c":1.0,"d":"2026-03-10"}},"days":{"2026-03-10":1.0}}
        """
        let st = try JSONDecoder().decode(SpendLedgerState.self, from: Data(v1.utf8))
        #expect(st.version == SpendLedgerState.currentVersion && st.tokenDays.isEmpty && st.sessions["abc"]?.t == nil)
        #expect(spendOf(st, day(10, 9)).today == 1.0)
    }

    @Test func v1SessionBornTodayCountsTokensOnFirstV2Sample() {
        var st = SpendLedgerState()
        st.dayKey = "2026-03-10"; st.lastSampleAt = day(10, 8).timeIntervalSince1970; st.partialSince = nil
        st.sessions[SpendLedger.hashID("a")] = .init(c: 1.0, d: "2026-03-10")
        st.sessions[SpendLedger.hashID("old")] = .init(c: 4.0, d: "2026-03-10")
        st = step(st, [sc("a", day(10, 6), 1.0, tk(30, 10)), sc("old", day(8, 6), 4.0, tk(9000, 9000))], day(10, 9))
        #expect(spendOf(st, day(10, 9)).todayTokens.input == 30)            // today's session counts, the old one is a baseline
        st = step(st, [sc("a", day(10, 6), 1.2, tk(35, 12)), sc("old", day(8, 6), 4.0, tk(9000, 9000))], day(10, 9, 1))
        #expect(spendOf(st, day(10, 9, 1)).todayTokens.input == 35)
    }

    @Test func tokenHistoryRoundTripsAndStaysPrivate() {
        let st = step(SpendLedgerState(), [sc("secret-session-id", day(10, 6), 2.0, tk(7, 8))], day(10, 8))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("r11-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SpendHistoryStore(url: dir.appendingPathComponent("spend.json"))
        #expect(store.save(st))
        #expect(store.load() == st)
        let raw = (try? String(contentsOf: store.url, encoding: .utf8)) ?? ""
        #expect(!raw.contains("secret-session-id"))
    }
}

@Suite struct PartialNoteTests {
    @Test func textAndVisibility() {
        #expect(PartialNote.text(partialSince: nil) == nil)
        let t = PartialNote.text(partialSince: day(10, 0, 55), calendar: cal, locale: Locale(identifier: "en_US"))!.replacingOccurrences(of: "\u{202F}", with: " ")
        #expect(t == "Counted since 12:55 AM, when the app started watching. Totals are complete from the next midnight.")
    }
    @Test func glyphGoneOnceAFullDayWasObserved() {
        var st = step(SpendLedgerState(), [sc("old", day(8, 10), 5.0, tk(1, 1))], day(9, 12))      // first run, old cost: partial
        #expect(spendOf(st, day(9, 12)).partialSince != nil)
        st = step(st, [sc("old", day(8, 10), 5.0, tk(1, 1))], day(9, 23, 59))
        st = step(st, [sc("old", day(8, 10), 5.0, tk(1, 1))], day(10, 0, 1))                       // rolled while running
        #expect(spendOf(st, day(10, 0, 1)).partialSince == nil)
    }
}

private func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.001 }

@Suite struct PanelPlacementTests {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 875)       // visible frame (menu bar excluded)
    private let size = CGSize(width: 340, height: 500)

    @Test func leftAlignedUnderButton() {
        // Item well inside the screen: the panel's left edge lines up with the item's left edge (the dot).
        let b = CGRect(x: 700, y: 875, width: 70, height: 24)
        let f = PanelPlacement.frame(button: b, size: size, visible: screen)
        #expect(near(f.minX, 700) && near(f.width, 340))
        #expect(near(f.maxY, 871))
    }
    @Test func nearRightEdgeShiftsLeftJustEnough() {
        // Item at x=1200: 1200+340 would run off the 1440 screen, so the panel is pushed left to the margin.
        let b = CGRect(x: 1200, y: 875, width: 70, height: 24)
        let f = PanelPlacement.frame(button: b, size: size, visible: screen)
        #expect(near(f.maxX, 1432) && near(f.width, 340))
        #expect(f.minX <= b.minX)
    }
    @Test func clampsAtRightEdge() {
        let b = CGRect(x: 1400, y: 875, width: 38, height: 24)
        let f = PanelPlacement.frame(button: b, size: size, visible: screen)
        #expect(near(f.maxX, 1432))
    }
    @Test func clampsAtLeftEdge() {
        let b = CGRect(x: 10, y: 875, width: 30, height: 24)
        let f = PanelPlacement.frame(button: b, size: size, visible: screen)
        #expect(f.minX == 10)   // left-aligned to the item, which is already inside the margin
    }
    @Test func secondScreenToTheLeftWithNegativeOrigin() {
        let left = CGRect(x: -1920, y: 0, width: 1920, height: 1055)
        let b = CGRect(x: -100, y: 1055, width: 60, height: 24)
        let f = PanelPlacement.frame(button: b, size: size, visible: left)
        #expect(near(f.maxX, -8) && f.minX >= left.minX + 8 && near(f.maxY, 1051))   // item near the left screen's right edge: clamped by the margin
        #expect(PanelPlacement.screenIndex(for: CGPoint(x: -70, y: 1060), frames: [screen, left]) == 1)
        #expect(PanelPlacement.screenIndex(for: CGPoint(x: 700, y: 400), frames: [screen, left]) == 0)
    }
    @Test func pointOutsideEveryScreenPicksTheNearest() {
        let left = CGRect(x: -1920, y: 0, width: 1920, height: 1055)
        #expect(PanelPlacement.screenIndex(for: CGPoint(x: -1950, y: 500), frames: [screen, left]) == 1)
        #expect(PanelPlacement.screenIndex(for: CGPoint(x: 5000, y: 500), frames: [screen, left]) == 0)
        #expect(PanelPlacement.screenIndex(for: .zero, frames: []) == 0)
    }
    @Test func notchlessAndNotchedMenuBarsBehaveTheSame() {
        // A taller menu bar (notch) only moves the visible frame's top; the panel hangs 6 pt below the button either way.
        let notched = CGRect(x: 0, y: 0, width: 1512, height: 944)
        let f = PanelPlacement.frame(button: CGRect(x: 1400, y: 944, width: 80, height: 38), size: size, visible: notched)
        #expect(near(f.maxY, 940))
    }
    @Test func tinyScreenShrinksThePanelToFit() {
        let tiny = CGRect(x: 0, y: 0, width: 300, height: 400)
        let f = PanelPlacement.frame(button: CGRect(x: 250, y: 400, width: 40, height: 24), size: size, visible: tiny)
        #expect(f.width == 300 - 16 && f.height <= 400 - 16)
        #expect(f.minX >= 8 && f.maxX <= 292 && f.minY >= 8)
    }
    @Test func heightChangeKeepsTheTopAnchored() {
        let b = CGRect(x: 1200, y: 875, width: 70, height: 24)
        let a = PanelPlacement.frame(button: b, size: CGSize(width: 340, height: 300), visible: screen)
        let c = PanelPlacement.frame(button: b, size: CGSize(width: 340, height: 560), visible: screen)
        #expect(a.maxY == c.maxY && a.maxX == c.maxX)
    }
    @Test func buttonAboveVisibleFrameDoesNotPushPanelOffscreen() {
        let b = CGRect(x: 1200, y: 900, width: 70, height: 24)   // visible frame top is 875
        #expect(PanelPlacement.frame(button: b, size: size, visible: screen).maxY <= 875)
    }
    @Test func partialFlagParses() {
        #expect(PreviewFlags.parse(["--partial", "open"]).partial == "open")
        #expect(PreviewFlags.parse(["--partial", "off"]).partial == "off")
        #expect(PreviewFlags.parse(["--partial", "x"]).partial == nil)
    }
    @Test func openPanelFlagNeedsFixtureRoot() {
        #expect(DebugFlags.openPanel(args: ["--root", "x", "--open-panel"]))
        #expect(!DebugFlags.openPanel(args: ["--open-panel"]))
    }
}
