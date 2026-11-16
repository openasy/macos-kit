import AppKit
import OpenAsyMacTheme

/// A general canvas (AppKit, layer-backed): drawing in world coordinates, scrolling (two fingers, wheel, space + drag,
/// middle button), zoom (pinch, ⌘ + wheel, keyboard), a selection rectangle, snapping to a grid, fit and export (PNG,
/// PDF). It knows nothing of the content: a subclass writes `contentBounds`, `drawContent` and its mouse and keyboard
/// handling (the ER diagram of OpenAsy Schema). The world's y axis points down.
///
/// The interface itself never zooms; only the canvas content does.
open class OACanvasView: NSView {
    // MARK: View state

    /// Zoom (1 = 100%)
    public private(set) var zoom: CGFloat = 1
    /// The world point at the view's top-left corner
    public private(set) var origin: CGPoint = .zero
    public var minZoom: CGFloat = 0.2
    public var maxZoom: CGFloat = 3
    /// Spacing of the background dots (grid), in world units; 0: no grid
    public var gridSize: CGFloat = 20
    public var showsGrid = true
    /// The view changed (zoom, scroll): the minimap and the zoom label refresh
    public var onViewportChange: (() -> Void)?
    /// The selection rectangle ended (a world rectangle; added to the selection when ⇧ is down)
    public var onMarquee: ((CGRect, Bool) -> Void)?

    private var marquee: (start: CGPoint, current: CGPoint)?
    private var panStart: (point: CGPoint, origin: CGPoint)?
    private var spaceDown = false
    private var magnifyStart: CGFloat = 1

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }
    public required init?(coder: NSCoder) { fatalError() }

    open override var isFlipped: Bool { true }
    open override var acceptsFirstResponder: Bool { true }
    open override var isOpaque: Bool { true }

    // MARK: For the subclass to write

    /// The content's bounds in the world (fit, minimap, export)
    open var contentBounds: CGRect { .zero }
    /// Draws the content. The context is in world coordinates (zoom and scroll applied). `visible`: the visible world
    /// area.
    open func drawContent(_ ctx: CGContext, visible: CGRect, export: Bool) {}
    /// Minimap pieces (world rectangle, colour)
    open var minimapItems: [(CGRect, NSColor)] { [] }
    /// Whether there is content at this world point (if not, a drag becomes a selection rectangle)
    open func hitsContent(_ p: CGPoint) -> Bool { false }
    /// Background colour
    open var backgroundColor: NSColor { OAMacTheme.current.nsWorkspace }

    // MARK: Transforms

    public func toWorld(_ p: CGPoint) -> CGPoint { CGPoint(x: origin.x + p.x / zoom, y: origin.y + p.y / zoom) }
    public func toView(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - origin.x) * zoom, y: (p.y - origin.y) * zoom) }
    public func toView(_ r: CGRect) -> CGRect { CGRect(origin: toView(r.origin), size: CGSize(width: r.width * zoom, height: r.height * zoom)) }
    public var visibleWorld: CGRect { CGRect(x: origin.x, y: origin.y, width: bounds.width / zoom, height: bounds.height / zoom) }
    public func worldPoint(_ e: NSEvent) -> CGPoint { toWorld(convert(e.locationInWindow, from: nil)) }

    /// Snapping to the grid
    public func snap(_ v: CGFloat) -> CGFloat { gridSize > 0 ? (v / gridSize).rounded() * gridSize : v }
    public func snap(_ p: CGPoint) -> CGPoint { CGPoint(x: snap(p.x), y: snap(p.y)) }

    // MARK: Zoom and scroll

    public func setZoom(_ z: CGFloat, around viewPoint: CGPoint? = nil) {
        let nz = min(maxZoom, max(minZoom, z))
        let anchor = viewPoint ?? CGPoint(x: bounds.midX, y: bounds.midY)
        let w = toWorld(anchor)
        zoom = nz
        origin = CGPoint(x: w.x - anchor.x / nz, y: w.y - anchor.y / nz)
        changed()
    }
    public func zoomIn() { setZoom(zoom * 1.2) }
    public func zoomOut() { setZoom(zoom / 1.2) }
    public func actualSize() { setZoom(1) }

    public func pan(by d: CGSize) {
        origin = CGPoint(x: origin.x + d.width / zoom, y: origin.y + d.height / zoom)
        changed()
    }

    /// Centres the view on a world point
    public func center(on p: CGPoint) {
        origin = CGPoint(x: p.x - bounds.width / 2 / zoom, y: p.y - bounds.height / 2 / zoom)
        changed()
    }

    /// Fits the content (at most 100%)
    public func fit(_ rect: CGRect? = nil, padding: CGFloat = 48, maxZoom cap: CGFloat = 1) {
        let r = rect ?? contentBounds
        guard r.width > 0, r.height > 0, bounds.width > 0, bounds.height > 0 else { return }
        let z = min(cap, max(minZoom, min((bounds.width - padding * 2) / r.width, (bounds.height - padding * 2) / r.height)))
        zoom = z
        origin = CGPoint(x: r.midX - bounds.width / 2 / z, y: r.midY - bounds.height / 2 / z)
        changed()
    }

    /// Scrolls a rectangle into view when it is not visible (keyboard navigation)
    public func reveal(_ r: CGRect, margin: CGFloat = 32) {
        let v = visibleWorld.insetBy(dx: margin / zoom, dy: margin / zoom)
        guard !v.contains(r) else { return }
        var o = origin
        if r.minX < v.minX { o.x -= v.minX - r.minX } else if r.maxX > v.maxX { o.x += min(r.maxX - v.maxX, r.minX - v.minX) }
        if r.minY < v.minY { o.y -= v.minY - r.minY } else if r.maxY > v.maxY { o.y += min(r.maxY - v.maxY, r.minY - v.minY) }
        origin = o
        changed()
    }

    func changed() {
        needsDisplay = true
        onViewportChange?()
    }

    // MARK: Drawing

    open override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        backgroundColor.setFill()
        bounds.fill()
        if showsGrid, gridSize > 0, zoom > 0.35 {
            let t = OAMacTheme.current
            ctx.setFillColor(t.nsBorder2.withAlphaComponent(0.55).cgColor)
            let v = visibleWorld
            let step = gridSize
            var x = (v.minX / step).rounded(.down) * step
            let r = max(0.8, 1.1 * min(zoom, 1.4))
            while x <= v.maxX {
                var y = (v.minY / step).rounded(.down) * step
                while y <= v.maxY {
                    let p = toView(CGPoint(x: x, y: y))
                    ctx.fillEllipse(in: CGRect(x: p.x - r / 2, y: p.y - r / 2, width: r, height: r))
                    y += step
                }
                x += step
            }
        }
        ctx.saveGState()
        ctx.scaleBy(x: zoom, y: zoom)
        ctx.translateBy(x: -origin.x, y: -origin.y)
        drawContent(ctx, visible: visibleWorld, export: false)
        ctx.restoreGState()
        if let m = marquee {
            let a = toView(m.start), b = toView(m.current)
            let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
            let t = OAMacTheme.current
            t.nsAccent.withAlphaComponent(0.1).setFill()
            r.fill()
            t.nsAccent.setStroke()
            let p = NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5))
            p.lineWidth = 1
            p.stroke()
        }
    }

    open override func layout() {
        super.layout()
        onViewportChange?()
    }

    // MARK: Events: scrolling, zoom

    open override func scrollWheel(with e: NSEvent) {
        if e.modifierFlags.contains(.command) {
            let d = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY : e.scrollingDeltaY * 8
            setZoom(zoom * (1 + d / 200), around: convert(e.locationInWindow, from: nil))
            return
        }
        let k: CGFloat = e.hasPreciseScrollingDeltas ? 1 : 10
        pan(by: CGSize(width: -e.scrollingDeltaX * k, height: -e.scrollingDeltaY * k))
    }

    open override func magnify(with e: NSEvent) {
        setZoom(zoom * (1 + e.magnification), around: convert(e.locationInWindow, from: nil))
    }

    open override func smartMagnify(with e: NSEvent) {
        if abs(zoom - 1) < 0.01 { fit() } else { setZoom(1, around: convert(e.locationInWindow, from: nil)) }
    }

    /// Dragging with space held or with the middle button scrolls; dragging on empty space draws a selection rectangle.
    /// A subclass calls `super.mouseDown` from its own mouseDown when nothing was hit.
    open override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        let p = convert(e.locationInWindow, from: nil)
        if spaceDown {
            panStart = (p, origin)
            NSCursor.closedHand.set()
            return
        }
        let w = toWorld(p)
        marquee = (w, w)
    }

    open override func mouseDragged(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if let s = panStart {
            origin = CGPoint(x: s.origin.x - (p.x - s.point.x) / zoom, y: s.origin.y - (p.y - s.point.y) / zoom)
            changed()
            return
        }
        if marquee != nil {
            marquee?.current = toWorld(p)
            autoscroll(with: e)
            needsDisplay = true
        }
    }

    open override func mouseUp(with e: NSEvent) {
        if panStart != nil {
            panStart = nil
            (spaceDown ? NSCursor.openHand : NSCursor.arrow).set()
            return
        }
        if let m = marquee {
            marquee = nil
            let r = CGRect(x: min(m.start.x, m.current.x), y: min(m.start.y, m.current.y), width: abs(m.start.x - m.current.x), height: abs(m.start.y - m.current.y))
            onMarquee?(r, e.modifierFlags.contains(.shift))
            needsDisplay = true
        }
    }

    open override func otherMouseDown(with e: NSEvent) { panStart = (convert(e.locationInWindow, from: nil), origin) }
    open override func otherMouseDragged(with e: NSEvent) { mouseDragged(with: e) }
    open override func otherMouseUp(with e: NSEvent) { panStart = nil }

    /// Space: the scrolling hand. A subclass calls `super.keyDown` for keys it does not handle.
    open override func keyDown(with e: NSEvent) {
        if e.keyCode == 49, !e.isARepeat { spaceDown = true; NSCursor.openHand.set(); return }
        if e.keyCode == 49 { return }
        let m = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if m.contains(.command) {
            switch e.charactersIgnoringModifiers {
            case "+", "=": zoomIn(); return
            case "-": zoomOut(); return
            case "0": if m.contains(.shift) { fit() } else { actualSize() }; return
            default: break
            }
        }
        super.keyDown(with: e)
    }

    open override func keyUp(with e: NSEvent) {
        if e.keyCode == 49 { spaceDown = false; NSCursor.arrow.set(); return }
        super.keyUp(with: e)
    }

    // MARK: Export

    /// An image of the content (PNG). `rect`: the world area (by default all content plus a margin), `scale`: 1, 2, 3.
    /// `background`: transparent when nil. The appearance (dark or light) is chosen with `appearance`.
    public func pngData(rect: CGRect? = nil, scale: CGFloat = 2, background: NSColor?, appearance: NSAppearance? = nil, padding: CGFloat = 24) -> Data? {
        let r = (rect ?? contentBounds).insetBy(dx: -padding, dy: -padding)
        guard r.width > 0, r.height > 0 else { return nil }
        let w = Int(r.width * scale), h = Int(r.height * scale)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let gc = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        rep.size = NSSize(width: r.width, height: r.height)
        render(into: gc, rect: r, scale: scale, height: CGFloat(h), background: background, appearance: appearance)
        return rep.representation(using: .png, properties: [:])
    }

    /// A PDF of the content (vector; text can be selected)
    public func pdfData(rect: CGRect? = nil, background: NSColor?, appearance: NSAppearance? = nil, padding: CGFloat = 24) -> Data? {
        let r = (rect ?? contentBounds).insetBy(dx: -padding, dy: -padding)
        guard r.width > 0, r.height > 0 else { return nil }
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: r.size)
        guard let consumer = CGDataConsumer(data: data as CFMutableData), let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        ctx.beginPDFPage(nil)
        let gc = NSGraphicsContext(cgContext: ctx, flipped: false)
        render(into: gc, rect: r, scale: 1, height: r.height, background: background, appearance: appearance)
        ctx.endPDFPage()
        ctx.closePDF()
        return data as Data
    }

    private func render(into gc: NSGraphicsContext, rect r: CGRect, scale: CGFloat, height: CGFloat, background: NSColor?, appearance: NSAppearance?) {
        let draw = {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = gc
            let ctx = gc.cgContext
            // The world's y axis points down: the context is flipped
            ctx.translateBy(x: 0, y: height)
            ctx.scaleBy(x: scale, y: -scale)
            if let background {
                ctx.setFillColor(background.cgColor)
                ctx.fill(CGRect(origin: .zero, size: r.size))
            }
            ctx.translateBy(x: -r.minX, y: -r.minY)
            let flipped = NSGraphicsContext(cgContext: ctx, flipped: true)
            NSGraphicsContext.current = flipped
            self.drawContent(ctx, visible: r, export: true)
            NSGraphicsContext.restoreGraphicsState()
        }
        if let appearance { appearance.performAsCurrentDrawingAppearance(draw) } else { draw() }
    }
}

/// Minimap: a small picture of the content and the visible area; clicking or dragging goes there.
open class OACanvasMinimap: NSView {
    public weak var canvas: OACanvasView?
    public init(canvas: OACanvasView) {
        self.canvas = canvas
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }
    public required init?(coder: NSCoder) { fatalError() }
    open override var isFlipped: Bool { true }

    /// The world area the map covers, and its scale
    private func frameInfo() -> (world: CGRect, scale: CGFloat, offset: CGPoint)? {
        guard let c = canvas else { return nil }
        let world = c.contentBounds.union(c.visibleWorld).insetBy(dx: -20, dy: -20)
        guard world.width > 0, world.height > 0 else { return nil }
        let s = min((bounds.width - 8) / world.width, (bounds.height - 8) / world.height)
        let off = CGPoint(x: (bounds.width - world.width * s) / 2, y: (bounds.height - world.height * s) / 2)
        return (world, s, off)
    }

    open override func draw(_ dirtyRect: NSRect) {
        let t = OAMacTheme.current
        let bg = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        t.nsPanel2.setFill(); bg.fill()
        t.nsBorder.setStroke(); bg.lineWidth = 1; bg.stroke()
        guard let c = canvas, let f = frameInfo() else { return }
        let map = { (r: CGRect) in CGRect(x: f.offset.x + (r.minX - f.world.minX) * f.scale, y: f.offset.y + (r.minY - f.world.minY) * f.scale, width: r.width * f.scale, height: r.height * f.scale) }
        for (r, color) in c.minimapItems {
            color.setFill()
            NSBezierPath(roundedRect: map(r), xRadius: 1.5, yRadius: 1.5).fill()
        }
        let v = map(c.visibleWorld).intersection(bounds.insetBy(dx: 2, dy: 2))
        t.nsAccent.setStroke()
        let p = NSBezierPath(rect: v.insetBy(dx: 0.5, dy: 0.5))
        p.lineWidth = 1.2
        p.stroke()
    }

    private func go(_ e: NSEvent) {
        guard let c = canvas, let f = frameInfo() else { return }
        let p = convert(e.locationInWindow, from: nil)
        c.center(on: CGPoint(x: f.world.minX + (p.x - f.offset.x) / f.scale, y: f.world.minY + (p.y - f.offset.y) / f.scale))
        needsDisplay = true
    }
    open override func mouseDown(with e: NSEvent) { go(e) }
    open override func mouseDragged(with e: NSEvent) { go(e) }
    open override func accessibilityPerformPress() -> Bool { canvas?.fit(); return true }
}
