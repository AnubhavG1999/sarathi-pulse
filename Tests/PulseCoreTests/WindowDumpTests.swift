import Testing
import Foundation
@testable import PulseCore

@Suite struct WindowDumpAndContrastTests {
    @Test func backdropFlagParses() {
        #expect(PreviewFlags.parse(["--backdrop", "photo"]).backdrop == .photo)
        #expect(PreviewFlags.parse(["--backdrop", "light"]).backdrop == .light)
        #expect(PreviewFlags.parse(["--backdrop", "bogus"]).backdrop == nil)
        #expect(PreviewFlags.parse([]).backdrop == nil)
    }
    @Test func dumpSwitch() {
        #expect(WindowDump.enabled(args: ["--dump-window"], env: [:]))
        #expect(WindowDump.enabled(args: [], env: ["SARATHI_DUMP_WINDOW": "1"]))
        #expect(!WindowDump.enabled(args: [], env: ["SARATHI_DUMP_WINDOW": "0"]))
    }
    @Test func dumpReportFormat() {
        let r = WindowDump.report(isOpaque: false, backgroundAlpha: 0, hasShadow: true, styleMask: 0x8000, frameSubviews: ["NSView", "NSVisualEffectView"])
        #expect(r == "window isOpaque=false backgroundAlpha=0.00 hasShadow=true styleMask=0x8000 frameSubviews=[NSView, NSVisualEffectView]")
        #expect(WindowDump.isTransparent(isOpaque: false, backgroundAlpha: 0))
        #expect(!WindowDump.isTransparent(isOpaque: true, backgroundAlpha: 0))
        #expect(!WindowDump.isTransparent(isOpaque: false, backgroundAlpha: nil))
    }
    @Test func contrastMath() {
        #expect(abs(Contrast.ratio(0, 1) - 21) < 0.01)
        #expect(Contrast.composite(fg: 1, alpha: 0.5, over: 0) == 0.5)
    }
    /// Secondary text (alpha .70) must stay >= AA (4.5) on glass over light/mid/dark backdrops, in both appearances.
    @Test func textContrastOnGlass() {
        // Dark: white text on a dark glass tint over backdrops of grey 0.1 / 0.35 (mid-dark). Glass dims busy backdrops.
        for backdrop in [0.1, 0.25, 0.4] {
            let surface = Contrast.composite(fg: 0.0, alpha: 0.35, over: backdrop) // dark vibrancy darkens the backdrop
            let text = Contrast.composite(fg: 1, alpha: 0.70, over: surface)
            #expect(Contrast.ratio(text, surface) >= 4.5)
        }
        for backdrop in [0.95, 0.75, 0.6] {
            let surface = Contrast.composite(fg: 1.0, alpha: 0.35, over: backdrop)  // light vibrancy lifts it
            let text = Contrast.composite(fg: 0, alpha: 0.70, over: surface)
            #expect(Contrast.ratio(text, surface) >= 4.5)
        }
    }
}
