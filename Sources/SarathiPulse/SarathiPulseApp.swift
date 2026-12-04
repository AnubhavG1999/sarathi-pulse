import SwiftUI
import AppKit
import PulseCore

@main
enum Entry {
    static func main() {
        signal(SIGPIPE, SIG_IGN)
        if let i = CommandLine.arguments.firstIndex(of: "--render-icons"), i + 1 < CommandLine.arguments.count {
            let out = CommandLine.arguments[i + 1]
            exit(MainActor.assumeIsolated { IconSheet.render(to: out) })
        }
        if let i = CommandLine.arguments.firstIndex(of: "--render-menubar"), i + 1 < CommandLine.arguments.count {
            let out = CommandLine.arguments[i + 1]
            exit(MainActor.assumeIsolated { MenuBarSheet.render(to: out) })
        }
        if CommandLine.arguments.contains("--render-preview") {
            MainActor.assumeIsolated { PreviewRenderer.start(AppConfig.current) }
            RunLoop.main.run()
        } else {
            MainActor.assumeIsolated {
                let app = NSApplication.shared
                let delegate = AppDelegate()
                AppDelegate.shared = delegate      // NSApplication.delegate is weak
                app.delegate = delegate
                app.setActivationPolicy(.accessory)
                app.run()
            }
        }
    }
}

/// `--render-preview out.png --root <dir> [--appearance dark|light] [--now <epoch>]`: offscreen PNG for visual QA.
@MainActor
enum PreviewRenderer {
    nonisolated static let cannedPS = "    1 5-01:02:03 /sbin/launchd\n 4242 12:30 /usr/local/bin/claude\n"

    static func start(_ cfg: AppConfig) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSApp.appearance = NSAppearance(named: cfg.appearanceDark ? .darkAqua : .aqua)
        Task { @MainActor in
            let code = await render(cfg)
            exit(code)
        }
    }

    private static func render(_ cfg: AppConfig) async -> Int32 {
        guard let out = cfg.previewPath, cfg.rootOverride != nil else {
            FileHandle.standardError.write(Data("--render-preview requires --root <fixture dir>\n".utf8)); return 2
        }
        let paths = HermesPaths.resolve(override: cfg.rootOverride)
        let live = CommandLine.arguments.contains("--live-ps")   // QA only: use the real ps list instead of the canned one
        // `--seed-history`: preview-only plan/spend history, kept in memory and never written.
        var seed: SpendLedgerState?
        if let p = cfg.flags.seedHistory {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: p)), let st = try? JSONDecoder().decode(SpendLedgerState.self, from: data) else {
                FileHandle.standardError.write(Data("--seed-history: unreadable history file\n".utf8)); return 2
            }
            seed = st
        }
        let loader = SnapshotLoader(paths: paths, ps: { live ? await ProcessScanner.runPS() : PreviewRenderer.cannedPS }, cwd: { _ in nil },
                                    initialLedger: seed)
        let model = PulseModel(config: cfg, prefs: Prefs(persist: false), loader: loader, autoStart: false)
        model.panelVisible = true   // the panel is shown in the render
        await model.refresh()
        let dark = cfg.appearanceDark
        let panel = PanelView(preview: true).environment(model)
        let view = PreviewStage(backdrop: cfg.flags.backdrop ?? (dark ? .dark : .light), dark: dark) { panel }
            .environment(\.colorScheme, dark ? .dark : .light)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        renderer.proposedSize = ProposedViewSize(width: PanelSizing.width + 2 * PreviewStage<PanelView>.margin, height: nil)
        guard let cg = renderer.cgImage else { FileHandle.standardError.write(Data("render failed\n".utf8)); return 1 }
        guard let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else { return 1 }
        do { try png.write(to: URL(fileURLWithPath: out)) } catch { FileHandle.standardError.write(Data("write failed\n".utf8)); return 1 }
        print("wrote \(out) \(cg.width)x\(cg.height)")
        return 0
    }
}

/// `--render-icons out.png`: every menu bar dot (shape x tone, ring frames) on dark and light bars, at 1x and magnified. QA only.
@MainActor
enum IconSheet {
    static func render(to path: String) -> Int32 {
        let shapes: [PulseState] = [.idle, .thinking, .working, .building, .problem]
        let tones: [IconTone] = [.green, .amber, .red]
        let cell: CGFloat = 18 * 4 + 8, pad: CGFloat = 12
        let cols = 8                      // ring frames
        let rows = shapes.count * tones.count
        let barW = CGFloat(cols) * cell + pad * 2 + 40
        let rowH = cell
        let barH = CGFloat(rows) * rowH + pad * 2
        let W = Int(barW * 2), H = Int(barH)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W * 2, pixelsHigh: H * 2, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return 1 }
        rep.size = NSSize(width: W, height: H)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .none
        ctx.cgContext.scaleBy(x: 2, y: 2)
        for (bi, bg) in [NSColor(white: 0.12, alpha: 1), NSColor(white: 0.95, alpha: 1)].enumerated() {
            let ox = CGFloat(bi) * barW
            bg.setFill(); NSRect(x: ox, y: 0, width: barW, height: barH).fill()
            for (si, shape) in shapes.enumerated() {
                for (ti, tone) in tones.enumerated() {
                    let row = si * tones.count + ti
                    let y = barH - pad - CGFloat(row + 1) * rowH
                    let spec = MenuBarIconSpec(shape: shape, tone: tone)
                    for f in 0..<(shape.isActive ? cols : 1) {
                        let img = IconRenderer.image(spec, frame: f)
                        img.draw(in: NSRect(x: ox + pad + 40 + CGFloat(f) * cell, y: y + 4, width: 72, height: 72))
                    }
                    // real size (1x/2x as the menu bar shows it)
                    IconRenderer.image(spec, frame: IconRenderer.staticFrame).draw(in: NSRect(x: ox + 12, y: y + rowH / 2 - 9, width: 18, height: 18))
                }
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let png = rep.representation(using: .png, properties: [:]), (try? png.write(to: URL(fileURLWithPath: path))) != nil else { return 1 }
        print("wrote \(path) \(rep.pixelsWide)x\(rep.pixelsHigh)")
        return 0
    }
}

/// The status item's text style (shared by the live status item and the `--render-menubar` QA sheet).
@MainActor
enum StatusTitle {
    static func attributed(_ amount: String, amber: Bool) -> NSAttributedString {
        var attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)]
        if amber { attrs[.foregroundColor] = IconRenderer.color(.amber) }
        return NSAttributedString(string: " " + amount, attributes: attrs)
    }
}

/// `--render-menubar out.png`: the status item (dot + text) in each billing mode, on dark and light bars, at real size and
/// magnified 3x. Text, colour and dot tone come from the same functions the live item uses (`MenuBarText`, `MenuBarStatus`)
/// on synthetic inputs, so the sheet cannot drift from the app. QA only: reads no files, writes only `out.png`.
@MainActor
enum MenuBarSheet {
    struct Case { let caption: String; let display: BillingDisplay; let spend: Spend; let budget: Double }

    static var cases: [Case] {
        func plan(_ p: Double) -> BillingDisplay {
            let w = PlanWindow(id: "week", label: "Week", usedPercent: p)
            return .plan(PlanView(windows: [PlanWindowView(window: w)], binding: w, provider: "anthropic"))
        }
        var api = Spend.empty; api.today = 1.95; api.apiToday = 1.95
        var dollars = Spend.empty; dollars.today = 0.42
        return [
            Case(caption: "Plan 62%", display: plan(62), spend: .empty, budget: 0),
            Case(caption: "Plan 85% (warn)", display: plan(85), spend: .empty, budget: 0),
            Case(caption: "API key fallback", display: .apiKey(fallback: FallbackInfo(reason: "seven_day")), spend: api, budget: 8),
            Case(caption: "Dollars", display: .dollars, spend: dollars, budget: 8),
        ]
    }

    static func render(to path: String) -> Int32 {
        let rows = cases
        let pad: CGFloat = 16, rowH: CGFloat = 3 * 22 + 14, captionW: CGFloat = 120, smallW: CGFloat = 80
        let barW = pad * 2 + captionW + smallW + 200
        let barH = pad * 2 + CGFloat(rows.count) * rowH
        let W = barW * 2
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * 2), pixelsHigh: Int(barH * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return 1 }
        rep.size = NSSize(width: W, height: barH)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.cgContext.scaleBy(x: 2, y: 2)
        for (bi, dark) in [true, false].enumerated() {
            let ox = CGFloat(bi) * barW
            NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
                (dark ? NSColor(white: 0.12, alpha: 1) : NSColor(white: 0.95, alpha: 1)).setFill()
                NSRect(x: ox, y: 0, width: barW, height: barH).fill()
                for (i, c) in rows.enumerated() {
                    let y = barH - pad - CGFloat(i + 1) * rowH
                    let text = MenuBarText.make(display: c.display, spend: c.spend, budget: c.budget, showBudget: true, show: true)
                    let spec = MenuBarStatus.spec(state: .idle, hermesFound: true, gateway: .unknown,
                                                  today: BillingDeriver.budgetFigure(c.display, spend: c.spend), budget: c.budget, showBudget: true, billing: c.display)
                    NSAttributedString(string: c.caption, attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
                        .draw(at: NSPoint(x: ox + pad, y: y + rowH / 2 - 7))
                    let title = NSMutableAttributedString(attributedString: StatusTitle.attributed(text.text ?? "", amber: text.amber))
                    if !text.amber { title.addAttribute(.foregroundColor, value: NSColor.labelColor, range: NSRange(location: 0, length: title.length)) }
                    drawItem(spec: spec, title: title, at: NSPoint(x: ox + pad + captionW, y: y + rowH / 2 - 11), scale: 1)
                    drawItem(spec: spec, title: title, at: NSPoint(x: ox + pad + captionW + smallW, y: y + 7), scale: 3)
                }
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let png = rep.representation(using: .png, properties: [:]), (try? png.write(to: URL(fileURLWithPath: path))) != nil else { return 1 }
        print("wrote \(path) \(rep.pixelsWide)x\(rep.pixelsHigh)")
        return 0
    }

    /// One 22 pt status item: 18 pt dot then the title, like `imagePosition = .imageLeading`.
    private static func drawItem(spec: MenuBarIconSpec, title: NSAttributedString, at o: NSPoint, scale s: CGFloat) {
        let t = NSAffineTransform(); t.translateX(by: o.x, yBy: o.y); t.scale(by: s)
        NSGraphicsContext.saveGraphicsState()
        t.concat()
        IconRenderer.image(spec, frame: IconRenderer.staticFrame).draw(in: NSRect(x: 0, y: 2, width: 18, height: 18))
        let sz = title.size()
        title.draw(at: NSPoint(x: 18, y: (22 - sz.height) / 2))
        NSGraphicsContext.restoreGraphicsState()
    }
}
