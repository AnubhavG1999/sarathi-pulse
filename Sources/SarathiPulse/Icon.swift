import AppKit
import Observation
import PulseCore

/// Colour status dot for the menu bar (non-template, 1x + 2x bitmaps, cached per spec and frame).
///
/// Shape: idle = plain dot, thinking = small hollow centre, working = solid, building = tiny square, problem = white "!".
/// Tone: green normal, amber attention, red problem. Active shapes carry a ring that expands and fades over `frames`.
@MainActor
enum IconRenderer {
    private static var cache: [MenuBarIconSpec: [NSImage?]] = [:]
    static let frames = IconAnimatorPolicy.frames
    static let canvas: CGFloat = 18
    /// Reduce Motion: a static dot with the ring at this frame.
    static let staticFrame = 2

    /// Cache slot of the ring-less dot (the ripple is a Core Animation layer then).
    private static let bareSlot = frames

    /// The dot without any ring: the status item shows this while a CALayer ripple runs on top.
    static func dotImage(_ spec: MenuBarIconSpec) -> NSImage {
        var row = cache[spec] ?? [NSImage?](repeating: nil, count: frames + 1)
        if let img = row[bareSlot] { return img }
        let img = render(spec, nil)
        row[bareSlot] = img
        cache[spec] = row
        return img
    }

    static func image(_ spec: MenuBarIconSpec, frame: Int) -> NSImage {
        let animated = spec.shape.isActive
        let i = animated ? ((frame % frames) + frames) % frames : 0
        var row = cache[spec] ?? [NSImage?](repeating: nil, count: frames + 1)
        if let img = row[i] { return img }
        let img = render(spec, i)
        row[i] = img
        cache[spec] = row
        return img
    }

    static var cachedImageCount: Int { cache.values.reduce(0) { $0 + $1.compactMap { $0 }.count } }

    static func color(_ tone: IconTone) -> NSColor {
        switch tone {
        case .green: NSColor(srgbRed: 0.204, green: 0.78, blue: 0.349, alpha: 1)    // #34C759
        case .amber: NSColor(srgbRed: 1.0, green: 0.69, blue: 0.125, alpha: 1)      // #FFB020
        case .red: NSColor(srgbRed: 1.0, green: 0.27, blue: 0.227, alpha: 1)        // #FF453A
        }
    }

    private static func render(_ spec: MenuBarIconSpec, _ i: Int?) -> NSImage {
        let size = NSSize(width: canvas, height: canvas)
        let img = NSImage(size: size)
        for scale in 1...2 {
            let px = Int(canvas) * scale
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                             hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                  let ctx = NSGraphicsContext(bitmapImageRep: rep) else { continue }
            rep.size = size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ctx
            ctx.imageInterpolation = .high
            ctx.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))   // bitmap contexts draw in pixels: map points to pixels
            draw(spec, i)
            NSGraphicsContext.restoreGraphicsState()
            img.addRepresentation(rep)
        }
        img.isTemplate = false
        return img
    }

    private static func draw(_ spec: MenuBarIconSpec, _ i: Int?) {
        let c = NSPoint(x: canvas / 2, y: canvas / 2)
        let base = color(spec.tone)
        let active = spec.shape.isActive
        let r: CGFloat = spec.shape == .problem ? 5.4 : 4.4

        // soft glow
        let glowR: CGFloat = active ? 8.6 : 7.4
        NSGradient(colors: [base.withAlphaComponent(active ? 0.50 : 0.42), base.withAlphaComponent(0)])?
            .draw(fromCenter: c, radius: 0, toCenter: c, radius: glowR, options: [])

        // expanding, fading ring
        if active, let i {
            let t = CGFloat(i) / CGFloat(frames)
            let rr = r + 0.4 + (8.6 - r - 0.4) * t
            base.withAlphaComponent(0.85 * (1 - t)).setStroke()
            let ring = NSBezierPath(ovalIn: NSRect(x: c.x - rr, y: c.y - rr, width: 2 * rr, height: 2 * rr))
            ring.lineWidth = 1.3
            ring.stroke()
        }

        // dot with a light top and a dark hairline rim (keeps the edge readable on light menu bars)
        let dot = NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        NSGraphicsContext.saveGraphicsState()
        dot.addClip()
        NSGradient(starting: base.blended(withFraction: 0.28, of: .white) ?? base, ending: base)?
            .draw(in: NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r), angle: -90)
        NSGraphicsContext.restoreGraphicsState()
        NSColor.black.withAlphaComponent(0.28).setStroke()
        dot.lineWidth = 0.6
        dot.stroke()

        switch spec.shape {
        case .thinking:
            let h: CGFloat = 1.7
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(ovalIn: NSRect(x: c.x - h, y: c.y - h, width: 2 * h, height: 2 * h)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
        case .building:
            NSColor.white.withAlphaComponent(0.95).setFill()
            NSBezierPath(roundedRect: NSRect(x: c.x - 1.6, y: c.y - 1.6, width: 3.2, height: 3.2), xRadius: 0.7, yRadius: 0.7).fill()
        case .problem:
            NSColor.white.setFill()
            NSBezierPath(roundedRect: NSRect(x: c.x - 0.85, y: c.y - 0.5, width: 1.7, height: 3.9), xRadius: 0.85, yRadius: 0.85).fill()
            NSBezierPath(ovalIn: NSRect(x: c.x - 0.95, y: c.y - 3.4, width: 1.9, height: 1.9)).fill()
        case .idle, .working:
            break
        }
    }
}

/// How the active-state ripple is drawn right now.
enum RippleMode: Equatable { case none, layer, frames }

/// Drives the menu bar ripple. Preferred: one CAShapeLayer on the status item button, animated by the render server
/// (scale 1 -> 2.2, opacity 0.9 -> 0, ~1.2 s, easeOut, repeating) so the app does no per-frame work. If the button cannot
/// be found it falls back to 8 cached frames at 6 fps. Reduce Motion or an inactive state: no animation at all.
@MainActor @Observable
final class IconAnimator {
    private(set) var frame = IconRenderer.staticFrame
    private(set) var mode: RippleMode = .none
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var layer: CAShapeLayer?
    @ObservationIgnored private var appliedKey: String?

    static let duration: CFTimeInterval = 1.2
    static let baseRadius: CGFloat = 4.8

    func update(active: Bool, spec: MenuBarIconSpec) {
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard active && !reduce && !FX.noRipple else {
            stopAll()
            if frame != IconRenderer.staticFrame { frame = IconRenderer.staticFrame }
            return
        }
        if attachLayer(spec) {
            task?.cancel(); task = nil
            if mode != .layer { mode = .layer }
            return
        }
        removeLayer()
        if mode != .frames { mode = .frames }
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(IconAnimatorPolicy.interval), tolerance: .milliseconds(30))
                guard let self, !Task.isCancelled else { return }
                self.frame = (self.frame + 1) % IconRenderer.frames
            }
        }
    }

    private func stopAll() {
        task?.cancel(); task = nil
        removeLayer()
        if mode != .none { mode = .none }
    }

    private func removeLayer() { layer?.removeAllAnimations(); layer?.removeFromSuperlayer(); layer = nil; appliedKey = nil }

    /// Our own status item's button (set by the app delegate).
    static weak var buttonOverride: NSStatusBarButton?

    /// The NSStatusBarButton of our status item.
    static func statusButton() -> NSStatusBarButton? {
        if let b = buttonOverride { return b }
        func find(_ v: NSView) -> NSStatusBarButton? {
            if let b = v as? NSStatusBarButton { return b }
            for s in v.subviews { if let b = find(s) { return b } }
            return nil
        }
        for w in NSApp.windows where String(describing: type(of: w)).contains("StatusBar") {
            if let c = w.contentView, let b = find(c) { return b }
        }
        return nil
    }

    private func attachLayer(_ spec: MenuBarIconSpec) -> Bool {
        guard let button = Self.statusButton() else { return false }
        button.wantsLayer = true
        guard let host = button.layer else { return false }
        let ring: CAShapeLayer
        if let l = layer, l.superlayer === host { ring = l }
        else {
            layer?.removeFromSuperlayer()
            ring = CAShapeLayer()
            ring.fillColor = nil
            ring.lineWidth = 1.3
            let r = Self.baseRadius
            ring.bounds = CGRect(x: 0, y: 0, width: 2 * r, height: 2 * r)
            ring.path = CGPath(ellipseIn: ring.bounds, transform: nil)
            ring.zPosition = 10
            host.addSublayer(ring)
            layer = ring; appliedKey = nil
        }
        // The dot is the leading 18 pt image of the label, vertically centred.
        let scale = button.window?.backingScaleFactor ?? 2
        ring.contentsScale = scale
        CATransaction.begin(); CATransaction.setDisableActions(true)
        ring.position = Self.dotCenter(in: button)
        ring.strokeColor = IconRenderer.color(spec.tone).cgColor
        CATransaction.commit()
        let key = "\(spec.tone)"
        if ring.animation(forKey: "ripple") == nil || appliedKey == nil {
            let scaleA = CABasicAnimation(keyPath: "transform.scale"); scaleA.fromValue = 1.0; scaleA.toValue = 2.2
            let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 0.9; fade.toValue = 0.0
            let g = CAAnimationGroup()
            g.animations = [scaleA, fade]
            g.duration = Self.duration
            g.repeatCount = .infinity
            g.timingFunction = CAMediaTimingFunction(name: .easeOut)
            g.isRemovedOnCompletion = false
            ring.add(g, forKey: "ripple")
        }
        appliedKey = key
        return true
    }

    /// Centre of the dot: asked of the status button's own cell, which knows where it draws the image
    /// (measured live: image slot x=10..28 in a 76 pt button; the SwiftUI label is NOT a subview).
    static func dotCenter(in button: NSStatusBarButton) -> CGPoint {
        if let cell = button.cell as? NSButtonCell {
            let r = cell.imageRect(forBounds: button.bounds)
            if r.width > 0 { return CGPoint(x: r.midX, y: button.bounds.midY) }
        }
        return CGPoint(x: 10 + IconRenderer.canvas / 2, y: button.bounds.midY)
    }
}
