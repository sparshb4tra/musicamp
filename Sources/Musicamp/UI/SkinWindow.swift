import AppKit
import UniformTypeIdentifiers

enum DragPhase { case began, moved, ended }

/// A hit area in a skin window, in skin pixels.
struct Control {
    enum Kind {
        /// Fires on mouse-up inside, like Winamp's buttons.
        case button(() -> Void)
        /// Gets every mouse position from press to release (sliders, seek bar, scrollbar).
        case drag((CGPoint, DragPhase) -> Void)
        /// Fires on mouse-down (menus, double-click targets).
        case press((NSEvent, CGPoint) -> Void)
    }
    let id: String
    let rect: CGRect
    let kind: Kind
}

final class SkinPanel: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Shows a window's framebuffer and turns mouse/keyboard input into skin-pixel coordinates.
final class SkinView: NSView {
    weak var owner: WinampWindow?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.magnificationFilter = .nearest
        layer?.minificationFilter = .nearest
        layer?.contentsGravity = .resize
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError() }

    private func point(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        let z = owner?.zoom ?? 1
        return CGPoint(x: p.x / z, y: p.y / z)
    }

    override func mouseDown(with event: NSEvent) { owner?.mouseDown(at: point(event), event: event) }
    override func mouseDragged(with event: NSEvent) { owner?.mouseDragged(at: point(event), event: event) }
    override func mouseUp(with event: NSEvent) { owner?.mouseUp(at: point(event), event: event) }
    override func rightMouseDown(with event: NSEvent) { owner?.rightMouseDown(event: event, in: self) }
    override func scrollWheel(with event: NSEvent) { owner?.scrollWheel(event) }
    override func keyDown(with event: NSEvent) {
        if owner?.keyDown(event) == true { return }
        if owner?.app.handleKey(event) != true { super.keyDown(with: event) }
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        owner?.redraw()
    }

    // Drop .wsz files to switch skins.
    private func skinURL(_ info: NSDraggingInfo) -> URL? {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return urls?.first { ["wsz", "zip"].contains($0.pathExtension.lowercased()) }
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { skinURL(sender) == nil ? [] : .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let url = skinURL(sender) else { return false }
        owner?.app.importSkin(at: url)
        return true
    }
}

/// Behaviour shared by the main, equalizer and playlist windows.
class WinampWindow: NSObject, NSWindowDelegate {
    unowned let app: AppModel
    let window: SkinPanel
    let view: SkinView
    private var canvas: Canvas?
    private let regionMask: CALayer = {
        let mask = CALayer()
        mask.contentsGravity = .resize
        return mask
    }()
    private var maskSource: (skin: Skin, name: String, scale: CGFloat, size: CGSize)?
    var pressed: String?
    private var activeDrag: Control?
    private(set) var isMovingWindow = false

    /// Size in skin pixels.
    var baseSize: CGSize { CGSize(width: 275, height: 116) }
    var zoom: CGFloat { app.settings.zoom }
    var regionName: String? { nil }
    /// A window drawn only from skin bitmaps renders one pixel per skin pixel and Core Animation enlarges it with
    /// nearest-neighbour filtering, which gives the same pixels for a fraction of the work. A window showing system-font
    /// text renders at full screen resolution so the text stays sharp.
    var drawsSystemText: Bool { false }
    var isActive: Bool { window.isKeyWindow }

    init(app: AppModel) {
        self.app = app
        window = SkinPanel(contentRect: NSRect(x: 0, y: 0, width: 275, height: 116), styleMask: [.borderless], backing: .buffered, defer: false)
        view = SkinView(frame: NSRect(x: 0, y: 0, width: 275, height: 116))
        super.init()
        view.owner = self
        window.contentView = view
        window.isOpaque = false
        window.backgroundColor = .clear
        // Canvases are sRGB. With the window in sRGB too, the window server colour-matches it to the display on the GPU,
        // instead of Core Animation converting every redraw on the CPU.
        window.colorSpace = .sRGB
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.acceptsMouseMovedEvents = true
        window.collectionBehavior = [.managed, .participatesInCycle]
        window.delegate = self
        applySize(keepTopLeft: false)
    }

    // MARK: Subclass hooks

    func render(_ c: Canvas) {}
    func controls() -> [Control] { [] }
    func scrollWheel(_ event: NSEvent) {}
    func doubleClicked(at p: CGPoint) {}
    /// Window-specific keys, tried before the app-wide ones.
    func keyDown(_ event: NSEvent) -> Bool { false }

    // MARK: Layout & drawing

    func applySize(keepTopLeft: Bool = true) {
        let size = NSSize(width: baseSize.width * zoom, height: baseSize.height * zoom)
        var frame = window.frame
        if keepTopLeft { frame.origin.y += frame.height - size.height }
        frame.size = size
        window.setFrame(frame, display: false)
        redraw()
    }

    func redraw() {
        let deviceScale = zoom * (window.screen?.backingScaleFactor ?? window.backingScaleFactor)
        let scale = drawsSystemText ? deviceScale : 1
        if canvas == nil || canvas!.size != baseSize || canvas!.scale != scale {
            canvas = Canvas(size: baseSize, scale: scale, skin: app.skin)
        }
        guard let canvas else { return }
        canvas.begin(skin: app.skin, clip: nil)
        render(canvas)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.layer?.contents = canvas.makeImage()
        updateRegionMask(deviceScale: deviceScale)
        CATransaction.commit()
    }

    /// The skin's region.txt shape, kept as a mask rendered once at screen resolution, so diagonal edges keep their
    /// fine steps even though the window itself renders at one pixel per skin pixel.
    private func updateRegionMask(deviceScale: CGFloat) {
        guard let layer = view.layer, let name = regionName, let path = app.skin.regions[name] else {
            view.layer?.mask = nil
            maskSource = nil
            return
        }
        if maskSource.map({ $0.skin !== app.skin || $0.name != name || $0.scale != deviceScale || $0.size != baseSize }) ?? true {
            guard let c = Canvas(size: baseSize, scale: deviceScale, skin: app.skin) else { return }
            c.begin(skin: app.skin, clip: path)
            c.fill(CGRect(origin: .zero, size: baseSize), CGColor(gray: 1, alpha: 1))
            regionMask.contents = c.makeImage()
            maskSource = (app.skin, name, deviceScale, baseSize)
        }
        // The size the window is being given, rather than layer.bounds, which can lag behind a resize.
        regionMask.frame = CGRect(x: 0, y: 0, width: baseSize.width * zoom, height: baseSize.height * zoom)
        if layer.mask !== regionMask { layer.mask = regionMask }
    }

    /// Renders at 1x into a standalone image (used by `--render` to compare against reference screenshots).
    func snapshot() -> CGImage? {
        guard let c = Canvas(size: baseSize, scale: 1, skin: app.skin) else { return nil }
        c.begin(skin: app.skin, clip: regionName.flatMap { app.skin.regions[$0] })
        render(c)
        return c.makeImage()
    }

    // MARK: Mouse

    func mouseDown(at p: CGPoint, event: NSEvent) {
        if event.clickCount == 2, controls().first(where: { $0.rect.contains(p) }) == nil {
            doubleClicked(at: p)
            return
        }
        guard let control = controls().last(where: { $0.rect.contains(p) }) else {
            if app.settings.pinned {
                app.flash("Pinned - unpin to move", seconds: 1.5)
                return
            }
            isMovingWindow = true
            app.windows.beginMove(self)
            return
        }
        switch control.kind {
        case .button:
            pressed = control.id
            activeDrag = control
        case .drag(let handler):
            pressed = control.id
            activeDrag = control
            handler(p, .began)
        case .press(let handler):
            handler(event, p)
        }
        redraw()
    }

    func mouseDragged(at p: CGPoint, event: NSEvent) {
        if isMovingWindow { app.windows.move(); return }
        guard let control = activeDrag else { return }
        switch control.kind {
        case .button:
            let inside = control.rect.contains(p)
            if (pressed != nil) != inside { pressed = inside ? control.id : nil; redraw() }
        case .drag(let handler):
            handler(p, .moved)
            redraw()
        case .press:
            break
        }
    }

    func mouseUp(at p: CGPoint, event: NSEvent) {
        if isMovingWindow {
            isMovingWindow = false
            app.windows.endMove()
            return
        }
        guard let control = activeDrag else { return }
        activeDrag = nil
        pressed = nil
        switch control.kind {
        case .button(let action):
            if control.rect.contains(p) { action() }
        case .drag(let handler):
            handler(p, .ended)
        case .press:
            break
        }
        redraw()
    }

    func rightMouseDown(event: NSEvent, in view: NSView) {
        NSMenu.popUpContextMenu(app.makeMenu(), with: event, for: view)
    }

    // MARK: NSWindowDelegate

    func windowDidBecomeKey(_ notification: Notification) { redraw() }
    func windowDidResignKey(_ notification: Notification) { redraw() }
    func windowDidMove(_ notification: Notification) { app.settings.saveFrame(of: self) }
    func windowDidChangeScreen(_ notification: Notification) { redraw() }
}

/// Moves windows like Winamp: dragging the main window carries everything docked to it, and windows snap to each other and to screen edges.
final class WindowManager {
    private unowned let app: AppModel
    private var group: [(WinampWindow, NSPoint)] = []
    private var startMouse = NSPoint.zero
    static let snapDistance: CGFloat = 10

    init(app: AppModel) { self.app = app }

    var all: [WinampWindow] { [app.mainWindow, app.equalizerWindow, app.playlistWindow].compactMap { $0 } }
    var visible: [WinampWindow] { all.filter { $0.window.isVisible } }

    func beginMove(_ w: WinampWindow) {
        startMouse = NSEvent.mouseLocation
        let members = w === app.mainWindow ? docked(to: w) : [w]
        group = members.map { ($0, $0.window.frame.origin) }
    }

    func move() {
        guard !group.isEmpty else { return }
        let mouse = NSEvent.mouseLocation
        var delta = CGVector(dx: mouse.x - startMouse.x, dy: mouse.y - startMouse.y)
        let moving = group.reduce(CGRect.null) { $0.union(CGRect(origin: $1.1, size: $1.0.window.frame.size)) }.offsetBy(dx: delta.dx, dy: delta.dy)
        let others = visible.filter { w in !group.contains { $0.0 === w } }.map(\.window.frame)
        let screen = (group.first?.0.window.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        let snap = Self.snap(moving, to: others, screen: screen)
        delta.dx += snap.dx
        delta.dy += snap.dy
        for (w, origin) in group { w.window.setFrameOrigin(NSPoint(x: origin.x + delta.dx, y: origin.y + delta.dy)) }
    }

    func endMove() { group = [] }

    /// Windows connected to `root` through touching edges.
    func docked(to root: WinampWindow) -> [WinampWindow] {
        var result = [root]
        var queue = [root]
        let candidates = visible
        while let w = queue.popLast() {
            for o in candidates where !result.contains(where: { $0 === o }) && Self.touching(w.window.frame, o.window.frame) {
                result.append(o)
                queue.append(o)
            }
        }
        return result
    }

    static func touching(_ a: CGRect, _ b: CGRect) -> Bool {
        let e: CGFloat = 1
        let vertical = (abs(a.minY - b.maxY) <= e || abs(a.maxY - b.minY) <= e) && a.minX < b.maxX && a.maxX > b.minX
        let horizontal = (abs(a.minX - b.maxX) <= e || abs(a.maxX - b.minX) <= e) && a.minY < b.maxY && a.maxY > b.minY
        return vertical || horizontal
    }

    static func snap(_ m: CGRect, to others: [CGRect], screen: CGRect) -> CGVector {
        let d = snapDistance
        var bestX: CGFloat?, bestY: CGFloat?
        func consider(_ v: CGFloat, _ best: inout CGFloat?) {
            if abs(v) <= d, best.map({ abs(v) < abs($0) }) ?? true { best = v }
        }
        for o in others {
            let overlapsY = m.minY < o.maxY + d && m.maxY > o.minY - d
            let overlapsX = m.minX < o.maxX + d && m.maxX > o.minX - d
            if overlapsY {
                consider(o.maxX - m.minX, &bestX)
                consider(o.minX - m.maxX, &bestX)
            }
            if overlapsX {
                consider(o.maxY - m.minY, &bestY)
                consider(o.minY - m.maxY, &bestY)
            }
            // Line up edges of windows stacked on top of each other / side by side.
            if abs(o.maxY - m.minY) <= d || abs(o.minY - m.maxY) <= d, overlapsX {
                consider(o.minX - m.minX, &bestX)
                consider(o.maxX - m.maxX, &bestX)
            }
            if abs(o.maxX - m.minX) <= d || abs(o.minX - m.maxX) <= d, overlapsY {
                consider(o.minY - m.minY, &bestY)
                consider(o.maxY - m.maxY, &bestY)
            }
        }
        consider(screen.minX - m.minX, &bestX)
        consider(screen.maxX - m.maxX, &bestX)
        consider(screen.minY - m.minY, &bestY)
        consider(screen.maxY - m.maxY, &bestY)
        return CGVector(dx: bestX ?? 0, dy: bestY ?? 0)
    }

    /// Slides windows back onto the screen after a size change: the main window's group as one, keeping its top-left in view.
    func fitOnScreen() {
        guard let main = app.mainWindow else { return }
        let group = docked(to: main)
        var groups = [group]
        for w in visible where !group.contains(where: { $0 === w }) { groups.append([w]) }
        for g in groups {
            let bounds = g.reduce(CGRect.null) { $0.union($1.window.frame) }
            guard let screen = (g[0].window.screen ?? NSScreen.main)?.visibleFrame else { continue }
            var dx: CGFloat = 0, dy: CGFloat = 0
            if bounds.maxX > screen.maxX { dx = screen.maxX - bounds.maxX }
            if bounds.minX + dx < screen.minX { dx = screen.minX - bounds.minX }
            if bounds.minY < screen.minY { dy = screen.minY - bounds.minY }
            if bounds.maxY + dy > screen.maxY { dy = screen.maxY - bounds.maxY }
            guard dx != 0 || dy != 0 else { continue }
            for w in g { w.window.setFrameOrigin(NSPoint(x: w.window.frame.minX + dx, y: w.window.frame.minY + dy)) }
        }
    }

    /// Resizes every window (zoom, shade, playlist resize) while keeping docked windows docked.
    func relayout(_ change: () -> Void) {
        guard let main = app.mainWindow else { change(); return }
        struct Link { let child: WinampWindow; let parent: WinampWindow; let edge: Edge; let offset: CGFloat }
        enum Edge { case below, above, right, left }
        var links: [Link] = []
        var placed: [WinampWindow] = [main]
        var queue: [WinampWindow] = [main]
        while !queue.isEmpty {
            let p = queue.removeFirst()
            let pf = p.window.frame
            for c in visible where !placed.contains(where: { $0 === c }) {
                let cf = c.window.frame
                guard Self.touching(pf, cf) else { continue }
                let edge: Edge = abs(cf.maxY - pf.minY) <= 1 ? .below : abs(cf.minY - pf.maxY) <= 1 ? .above : abs(cf.minX - pf.maxX) <= 1 ? .right : .left
                let offset = edge == .below || edge == .above ? cf.minX - pf.minX : cf.maxY - pf.maxY
                links.append(Link(child: c, parent: p, edge: edge, offset: offset))
                placed.append(c)
                queue.append(c)
            }
        }
        let oldZoom = main.window.frame.width / main.baseSize.width
        change()
        let factor = main.window.frame.width / main.baseSize.width / oldZoom
        for l in links {
            let pf = l.parent.window.frame
            var cf = l.child.window.frame
            switch l.edge {
            case .below: cf.origin = NSPoint(x: pf.minX + l.offset * factor, y: pf.minY - cf.height)
            case .above: cf.origin = NSPoint(x: pf.minX + l.offset * factor, y: pf.maxY)
            case .right: cf.origin = NSPoint(x: pf.maxX, y: pf.maxY + l.offset * factor - cf.height)
            case .left: cf.origin = NSPoint(x: pf.minX - cf.width, y: pf.maxY + l.offset * factor - cf.height)
            }
            l.child.window.setFrameOrigin(cf.origin)
        }
    }
}
