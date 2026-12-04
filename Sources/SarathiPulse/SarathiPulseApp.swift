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
        let loader = SnapshotLoader(paths: paths, ps: { live ? await ProcessScanner.runPS() : PreviewRenderer.cannedPS }, cwd: { _ in nil })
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
