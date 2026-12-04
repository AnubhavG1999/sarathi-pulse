import SwiftUI
import PulseCore

/// Preview-only test wallpaper. Drawn in absolute coordinates (independent of view size) so a blurred copy can be
/// aligned behind the panel to imitate the glass blur. Taller than any panel render: the stage clips it to the panel's
/// natural height, so it must never be the limit (at 1000 pt a tall fallback panel ran past it and the bottom was blank).
struct Wallpaper: View {
    let kind: PreviewBackdrop
    static let size = CGSize(width: 520, height: 3000)
    var body: some View {
        Canvas { ctx, size in
            let r = CGRect(origin: .zero, size: size)
            switch kind {
            case .light: ctx.fill(Path(r), with: .color(Color(white: 0.93)))
            case .dark: ctx.fill(Path(r), with: .color(Color(white: 0.10)))
            case .photo:
                ctx.fill(Path(r), with: .linearGradient(Gradient(colors: [Color(red: 0.96, green: 0.62, blue: 0.35), Color(red: 0.55, green: 0.30, blue: 0.62), Color(red: 0.10, green: 0.22, blue: 0.40)]),
                                                       startPoint: .zero, endPoint: CGPoint(x: size.width * 0.4, y: size.height)))
                var seed: UInt64 = 0x9E3779B97F4A7C15
                func rnd() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(1 << 31) }
                for _ in 0..<Int(260 * size.height / 1000) {   // photo-like noise: soft blobs of varying brightness (same density at any height)
                    let rad = 6 + rnd() * 46
                    let c = CGPoint(x: rnd() * size.width, y: rnd() * size.height)
                    let v = rnd()
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - rad, y: c.y - rad, width: rad * 2, height: rad * 2)),
                             with: .color(Color(white: v, opacity: 0.16)))
                }
            }
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
    }
}

/// Offscreen stand-in for the desktop around the panel: wallpaper, a blurred copy behind the panel (glass blur),
/// and a window-shadow imitation (the live app gets the real one from the window).
struct PreviewStage<Content: View>: View {
    static var margin: CGFloat { 40 }
    let backdrop: PreviewBackdrop
    let dark: Bool
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.panel, style: .continuous)
        content
            .background {
                GeometryReader { g in
                    let f = g.frame(in: .named("stage"))
                    Wallpaper(kind: backdrop).blur(radius: 22).offset(x: -f.minX, y: -f.minY)
                        .frame(width: g.size.width, height: g.size.height, alignment: .topLeading).clipped()
                        .clipShape(shape)
                        .shadow(color: .black.opacity(0.35), radius: 22, y: 10)
                }
            }
            .padding(Self.margin)
            .background(alignment: .topLeading) { Wallpaper(kind: backdrop) }
            .coordinateSpace(name: "stage")
            .clipped()
    }
}
