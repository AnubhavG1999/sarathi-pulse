import SwiftUI
import AppKit
import QuartzCore
import PulseCore

/// Seconds digits drawn with Core Animation: per CHANGED digit one CABasicAnimation pair (old slides up and fades,
/// new rises from below), executed by the render server, so the main thread does no per-frame work
/// (SwiftUI animation re-renders the whole panel every frame). No timers.
struct OdometerText: NSViewRepresentable {
    let text: String          // e.g. "59s"
    var size: CGFloat = 11.5
    var color: Color = Theme.textSecondary
    var animate: Bool

    static func font(_ size: CGFloat) -> NSFont { .monospacedDigitSystemFont(ofSize: size, weight: .regular) }

    nonisolated static func ascender(_ size: CGFloat) -> CGFloat {
        NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular).ascender
    }

    func makeNSView(context: Context) -> OdometerView { OdometerView(font: Self.font(size)) }
    func updateNSView(_ v: OdometerView, context: Context) {
        // Resolve in the SwiftUI environment (appearance, opacity) so it matches neighbouring Text exactly.
        v.setColor(color.resolve(in: context.environment).cgColor)
        v.set(text, animate: animate)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: OdometerView, context: Context) -> CGSize? { nsView.fitted(for: text) }
}

final class OdometerView: NSView {
    private let font: NSFont
    private var color: CGColor = NSColor.secondaryLabelColor.cgColor
    private var digits: [Character] = []
    private var suffix = ""
    private var slots: [CALayer] = []        // clipped containers, one per digit
    private var suffixLayer = CATextLayer()
    private let lineH: CGFloat
    private let advance: CGFloat

    init(font: NSFont) {
        self.font = font
        lineH = ceil(font.ascender - font.descender)
        advance = ("0" as NSString).size(withAttributes: [.font: font]).width
        super.init(frame: .zero)
        wantsLayer = true
        layer?.isOpaque = false
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }

    func setColor(_ c: CGColor) { if c != color { color = c; recolor() } }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); recolor() }
    override var firstBaselineOffsetFromTop: CGFloat { font.ascender }

    func fitted(for text: String) -> CGSize {
        let (d, s) = OdometerLogic.split(text)
        let sw = (s as NSString).size(withAttributes: [.font: font]).width
        let w = OdometerLogic.width(digitCount: d.count, digitAdvance: Double(advance), suffixWidth: Double(sw))
        return CGSize(width: ceil(w), height: lineH)
    }

    private func makeText(_ s: String) -> CATextLayer {
        let t = CATextLayer()
        t.string = s; t.font = font; t.fontSize = font.pointSize
        t.foregroundColor = color
        t.contentsScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        t.allowsFontSubpixelQuantization = false
        t.isOpaque = false
        t.alignmentMode = .left
        return t
    }

    private func recolor() {
        let scale = window?.backingScaleFactor ?? 2
        for slot in slots {
            for case let t as CATextLayer in slot.sublayers ?? [] { t.foregroundColor = color; t.contentsScale = scale }
        }
        suffixLayer.foregroundColor = color; suffixLayer.contentsScale = scale
    }

    func set(_ text: String, animate: Bool) {
        let (nd, ns) = OdometerLogic.split(text)
        if nd.count != slots.count || ns != suffix {
            rebuild(nd, ns)   // digit count changed (or first call): instant, no animation
            return
        }
        let changed = OdometerLogic.changedPositions(old: digits, new: nd)
        for i in changed {
            guard let cur = slots[i].sublayers?.first as? CATextLayer else { continue }
            let oldChar = digits[i]
            CATransaction.begin(); CATransaction.setDisableActions(true)
            cur.string = String(nd[i])
            CATransaction.commit()
            guard animate else { continue }
            roll(slot: slots[i], cur: cur, oldChar: oldChar)
        }
        digits = nd
    }

    private func rebuild(_ nd: [Character], _ ns: String) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        slots.forEach { $0.removeFromSuperlayer() }
        suffixLayer.removeFromSuperlayer()
        slots = nd.indices.map { i in
            let c = CALayer()
            c.masksToBounds = true
            c.frame = CGRect(x: CGFloat(i) * advance, y: 0, width: advance, height: lineH)
            let t = makeText(String(nd[i])); t.frame = c.bounds
            c.addSublayer(t); layer?.addSublayer(c)
            return c
        }
        suffixLayer = makeText(ns)
        let sw = ceil((ns as NSString).size(withAttributes: [.font: font]).width)
        suffixLayer.frame = CGRect(x: CGFloat(nd.count) * advance, y: 0, width: sw, height: lineH)
        layer?.addSublayer(suffixLayer)
        CATransaction.commit()
        digits = nd; suffix = ns
        invalidateIntrinsicContentSize()
    }

    /// New digit rises from below; a transient copy of the old digit slides up and fades. Render-server animations only.
    private func roll(slot: CALayer, cur: CATextLayer, oldChar: Character) {
        let old = makeText(String(oldChar)); old.frame = slot.bounds
        let dy = lineH * 0.6
        func anim(_ key: String, _ from: Double, _ to: Double, on l: CALayer) {
            let a = CABasicAnimation(keyPath: key)
            a.fromValue = from; a.toValue = to
            a.duration = 0.22; a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            l.add(a, forKey: key)
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { old.removeFromSuperlayer() }
        CATransaction.setDisableActions(true)
        slot.addSublayer(old)
        old.opacity = 0
        anim("transform.translation.y", 0, Double(dy), on: old)
        anim("opacity", 1, 0, on: old)
        anim("transform.translation.y", -Double(dy), 0, on: cur)
        anim("opacity", 0, 1, on: cur)
        CATransaction.commit()
    }
}
