import AppKit

/// The classic 275x116 player. Everything here drives the Music app.
final class MainWindow: WinampWindow {
    override var baseSize: CGSize { CGSize(width: 275, height: app.settings.shade ? 14 : 116) }
    override var regionName: String? { app.settings.shade ? "windowshade" : "normal" }
    override var drawsSystemText: Bool { !app.settings.shade && !app.isGlyphable(app.marqueeText) }

    private var seekFraction: Double?
    private var seekHoldUntil: TimeInterval = 0
    private var heldSeek: Double = 0
    private var volumeDrag: Int?
    private var volumeHoldUntil: TimeInterval = 0
    private var lastVolumeSend: TimeInterval = 0

    private let visLayer = CALayer()
    private var visCanvas: Canvas?

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var state: MusicState { app.music.state }

    override init(app: AppModel) {
        super.init(app: app)
        visLayer.magnificationFilter = .nearest
        visLayer.minificationFilter = .nearest
        visLayer.contentsGravity = .resize
        visLayer.isHidden = true
        view.layer?.addSublayer(visLayer)
    }

    override func redraw() {
        super.redraw()
        redrawVisualizer()
    }

    /// The visualiser animates on its own small layer, so the rest of the window only redraws when something on it changes.
    func redrawVisualizer() {
        let show = !app.settings.shade && app.settings.visMode != .off
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        visLayer.isHidden = !show
        if show {
            if visCanvas == nil { visCanvas = Canvas(size: CGSize(width: 76, height: 16), scale: 1, skin: app.skin) }
            if let c = visCanvas {
                c.begin(skin: app.skin, clip: nil)
                app.drawVisualizer(c, at: .zero)
                let flipped = view.layer?.isGeometryFlipped ?? true
                visLayer.frame = CGRect(x: 24 * zoom, y: flipped ? 43 * zoom : view.bounds.height - 59 * zoom, width: 76 * zoom, height: 16 * zoom)
                visLayer.contents = c.makeImage()
            }
        }
        CATransaction.commit()
    }

    /// Everything on the main window that changes with time alone; a full redraw happens only when this changes.
    var timeSignature: [Int] {
        let pos = displayedPosition()
        let d = state.track?.duration ?? 0
        return [app.marqueeStep, app.marqueeText.hashValue, Int(pos), d > 0 ? Int((min(1, pos / d) * 219).rounded()) : -1,
                state.playState == .paused ? Int(now * 2) % 2 : 0, app.visIsLive ? 1 : 0]
    }
    private var hasTrack: Bool { state.track != nil && state.playState != .stopped }

    var displayedVolume: Int { volumeDrag ?? (now < volumeHoldUntil ? app.pendingVolume : state.volume) }

    func displayedPosition() -> Double {
        if let f = seekFraction { return f * (state.track?.duration ?? 0) }
        if now < seekHoldUntil { return heldSeek }
        return state.position(at: now)
    }

    // MARK: Drawing

    override func render(_ c: Canvas) {
        if app.settings.shade { renderShade(c); return }
        c.drawClipped(.main, source: CGRect(x: 0, y: 0, width: 275, height: 116), at: .zero)
        c.draw(isActive ? S.titleBarActive : S.titleBar, at: 0, 0)
        drawTitleButtons(c, shade: false)

        c.draw(S.clutterBar, at: 10, 22)
        if pressed == "clutterO" { c.draw(S.clutterO, at: 10, 25) }
        if app.settings.alwaysOnTop || app.settings.pinned || pressed == "clutterA" { c.draw(S.clutterA, at: 10, 33) }
        if pressed == "clutterI" { c.draw(S.clutterI, at: 10, 40) }
        if app.settings.zoom > 1 || pressed == "clutterD" { c.draw(S.clutterD, at: 10, 47) }
        if pressed == "clutterV" { c.draw(S.clutterV, at: 10, 55) }

        switch state.playState {
        case .playing:
            c.draw(S.playing, at: 26, 28)
            c.draw(app.visIsLive ? S.working : S.notWorking, at: 24, 28)
        case .paused: c.draw(S.paused, at: 26, 28)
        case .stopped: c.draw(S.stopped, at: 26, 28)
        }

        if hasTrack { drawTime(c) }
        drawMarquee(c)

        if hasTrack, let t = state.track {
            // Like Winamp, rates of 1000 kbps and up (lossless) read in hundreds: 1411 -> "14H".
            if t.bitRate > 0 { c.bitmapText(t.bitRate < 1000 ? String(format: "%3d", t.bitRate) : String(format: "%2dH", min(t.bitRate / 100, 99)), at: CGPoint(x: 111, y: 43), width: 15) }
            if t.sampleRate > 0 { c.bitmapText(String(String(t.sampleRate / 1000).prefix(2)), at: CGPoint(x: 156, y: 43), width: 10) }
        }
        c.draw(hasTrack ? S.stereoActive : S.stereo, at: 239, 41)
        c.draw(S.mono, at: 212, 41)

        app.drawVisualizer(c, at: CGPoint(x: 24, y: 43))

        let vol = displayedVolume
        let frame = Int((Double(vol) / 100 * 28).rounded())
        c.drawClipped(.volume, source: CGRect(x: 0, y: max(0, frame - 1) * 15, width: 68, height: 13), at: CGPoint(x: 107, y: 57))
        let volThumb = pressed == "volume" ? S.sliderThumbPressed : S.sliderThumb
        if app.skin.has(volThumb) { c.draw(volThumb, at: 107 + (Double(vol) / 100 * 51).rounded(), 58) }

        let bal = app.settings.balance
        c.drawClipped(.balance, source: CGRect(x: 9, y: Int(Double(abs(bal)) / 100 * 27) * 15, width: 38, height: 13), at: CGPoint(x: 177, y: 57))
        let balThumb = Sprite(.balance, pressed == "balance" ? 0 : 15, 422, 14, 11)
        if app.skin.has(balThumb) { c.draw(balThumb, at: 177 + (Double(bal + 100) / 200 * 24).rounded(), 58) }

        c.draw(S.eqButton[(app.settings.equalizerVisible ? 2 : 0) + (pressed == "eq" ? 1 : 0)], at: 219, 58)
        c.draw(S.plButton[(app.settings.playlistVisible ? 2 : 0) + (pressed == "pl" ? 1 : 0)], at: 242, 58)

        c.draw(S.positionBackground, at: 16, 72)
        if hasTrack, let d = state.track?.duration, d > 0 {
            let f = seekFraction ?? min(1, displayedPosition() / d)
            c.draw(seekFraction != nil ? S.positionThumbPressed : S.positionThumb, at: 16 + (f * 219).rounded(), 72)
        }

        let buttons: [(String, (Sprite, Sprite), CGFloat, CGFloat)] = [
            ("prev", S.previous, 16, 88), ("play", S.play, 39, 88), ("pause", S.pause, 62, 88),
            ("stop", S.stop, 85, 88), ("next", S.next, 108, 88), ("eject", S.eject, 136, 89),
        ]
        for (id, sprites, x, y) in buttons { c.draw(pressed == id ? sprites.1 : sprites.0, at: x, y) }
        c.draw(S.shuffle[(state.shuffle ? 2 : 0) + (pressed == "shuffle" ? 1 : 0)], at: 164, 89)
        c.draw(S.repeatButton[(state.repeatMode != .off ? 2 : 0) + (pressed == "repeat" ? 1 : 0)], at: 210, 89)
    }

    private func drawTitleButtons(_ c: Canvas, shade: Bool) {
        switch pressed {
        case "options": c.draw(S.optionsPressed, at: 6, 3)
        case "minimize": c.draw(S.minimizePressed, at: 244, 3)
        case "shade": c.draw(shade ? S.unshadePressed : S.shadePressed, at: 254, 3)
        case "close": c.draw(S.closePressed, at: 264, 3)
        default: break
        }
    }

    private func drawTime(_ c: Canvas) {
        // Winamp blinks the clock while paused.
        if state.playState == .paused, Int(now * 2) % 2 == 1 { return }
        let duration = state.track?.duration ?? 0
        let pos = displayedPosition()
        let shown = app.settings.timeRemaining ? max(0, duration - pos) : pos
        let minutes = min(99, Int(shown) / 60), seconds = Int(shown) % 60
        let sheet = app.skin.digitSheet
        for (d, x) in zip([minutes / 10, minutes % 10, seconds / 10, seconds % 10], [48, 60, 78, 90]) {
            c.draw(Sprite(sheet, d * 9, 0, 9, 13), at: CGFloat(x), 26)
        }
        if app.settings.timeRemaining {
            if sheet == .numsEx { c.draw(Sprite(.numsEx, 99, 0, 9, 13), at: 36, 26) } else { c.draw(Sprite(.numbers, 20, 6, 5, 1), at: 38, 32) }
        }
    }

    private func drawMarquee(_ c: Canvas) {
        let text = app.marqueeText
        let origin = CGPoint(x: 111, y: 27)
        if app.isGlyphable(text) {
            if text.count * 5 > 154 {
                let looped = text + "  ***  "
                c.bitmapText(looped, at: origin, width: 154, offset: CGFloat(app.marqueeStep % looped.count) * 5, loop: true)
            } else {
                c.bitmapText(text, at: origin, width: 154)
            }
        } else {
            app.drawSystemMarquee(c, text: text, in: CGRect(x: 111, y: 26, width: 154, height: 8))
        }
    }

    private func renderShade(_ c: Canvas) {
        c.draw(isActive ? S.shadeBackgroundActive : S.shadeBackground, at: 0, 0)
        drawTitleButtons(c, shade: true)
        if hasTrack {
            let pos = displayedPosition()
            if !(state.playState == .paused && Int(now * 2) % 2 == 1) {
                let shown = app.settings.timeRemaining ? max(0, (state.track?.duration ?? 0) - pos) : pos
                c.bitmapText(String(format: "%@%02d:%02d", app.settings.timeRemaining ? "-" : " ", min(99, Int(shown) / 60), Int(shown) % 60),
                             at: CGPoint(x: 125, y: 4), width: 30)
            }
            c.draw(S.shadePositionBackground, at: 226, 4)
            if let d = state.track?.duration, d > 0 {
                let f = seekFraction ?? min(1, pos / d)
                c.draw(S.shadePositionThumb, at: 226 + (f * 14).rounded(), 4)
            }
        }
    }

    // MARK: Controls

    override func controls() -> [Control] {
        var list: [Control] = [
            Control(id: "options", rect: CGRect(x: 6, y: 3, width: 9, height: 9), kind: .press { [unowned self] e, _ in popMenu(app.makeMenu(), id: "options", event: e) }),
            Control(id: "minimize", rect: CGRect(x: 244, y: 3, width: 9, height: 9), kind: .button { [unowned self] in app.hideWindows() }),
            Control(id: "shade", rect: CGRect(x: 254, y: 3, width: 9, height: 9), kind: .button { [unowned self] in app.toggleShade() }),
            Control(id: "close", rect: CGRect(x: 264, y: 3, width: 9, height: 9), kind: .button { NSApp.terminate(nil) }),
        ]
        if app.settings.shade {
            let transport: [(String, CGFloat, CGFloat, () -> Void)] = [
                ("prev", 169, 7, { [unowned self] in app.music.previous() }), ("play", 176, 10, { [unowned self] in app.play() }),
                ("pause", 186, 9, { [unowned self] in app.music.playPause() }), ("stop", 195, 9, { [unowned self] in app.music.stop() }),
                ("next", 204, 10, { [unowned self] in app.music.next() }),
            ]
            list += transport.map { id, x, w, action in Control(id: id, rect: CGRect(x: x, y: 2, width: w, height: 10), kind: .button(action)) }
            list.append(Control(id: "eject", rect: CGRect(x: 215, y: 2, width: 10, height: 10), kind: .press { [unowned self] _, _ in app.showPlaylistPicker(in: view) }))
            list.append(Control(id: "time", rect: CGRect(x: 125, y: 3, width: 30, height: 8), kind: .button { [unowned self] in app.settings.timeRemaining.toggle(); redraw() }))
            if hasTrack { list.append(Control(id: "position", rect: CGRect(x: 226, y: 4, width: 17, height: 7), kind: .drag { [unowned self] p, ph in seek(p.x - 226 - 1.5, range: 14, phase: ph) })) }
            return list
        }
        list += [
            Control(id: "clutterO", rect: CGRect(x: 10, y: 25, width: 8, height: 8), kind: .press { [unowned self] e, _ in popMenu(app.makeMenu(), id: "clutterO", event: e) }),
            Control(id: "clutterA", rect: CGRect(x: 10, y: 33, width: 8, height: 7), kind: .button { [unowned self] in app.toggleAlwaysOnTop() }),
            Control(id: "clutterI", rect: CGRect(x: 10, y: 40, width: 8, height: 7), kind: .button { [unowned self] in app.showTrackInfo() }),
            Control(id: "clutterD", rect: CGRect(x: 10, y: 47, width: 8, height: 8), kind: .button { [unowned self] in app.toggleDoubleSize() }),
            Control(id: "clutterV", rect: CGRect(x: 10, y: 55, width: 8, height: 7), kind: .press { [unowned self] e, _ in popMenu(app.makeVisualizerMenu(), id: "clutterV", event: e) }),
            Control(id: "time", rect: CGRect(x: 36, y: 26, width: 63, height: 13), kind: .button { [unowned self] in app.settings.timeRemaining.toggle(); redraw() }),
            Control(id: "vis", rect: CGRect(x: 24, y: 43, width: 76, height: 16), kind: .button { [unowned self] in app.cycleVisualizer() }),
            Control(id: "volume", rect: CGRect(x: 107, y: 57, width: 68, height: 13), kind: .drag { [unowned self] p, ph in
                dragVolume(to: Int((max(0, min(1, (p.x - 107 - 7) / 51)) * 100).rounded()), ph)
            }),
            Control(id: "balance", rect: CGRect(x: 177, y: 57, width: 38, height: 13), kind: .drag { [unowned self] p, ph in
                app.dragBalance(to: Int(((max(0, min(1, (p.x - 177 - 7) / 24)) * 200) - 100).rounded()), ph)
            }),
            Control(id: "eq", rect: CGRect(x: 219, y: 58, width: 23, height: 12), kind: .button { [unowned self] in app.toggleEqualizer() }),
            Control(id: "pl", rect: CGRect(x: 242, y: 58, width: 23, height: 12), kind: .button { [unowned self] in app.togglePlaylist() }),
            Control(id: "prev", rect: CGRect(x: 16, y: 88, width: 23, height: 18), kind: .button { [unowned self] in app.music.previous() }),
            Control(id: "play", rect: CGRect(x: 39, y: 88, width: 23, height: 18), kind: .button { [unowned self] in app.play() }),
            Control(id: "pause", rect: CGRect(x: 62, y: 88, width: 23, height: 18), kind: .button { [unowned self] in app.music.playPause() }),
            Control(id: "stop", rect: CGRect(x: 85, y: 88, width: 23, height: 18), kind: .button { [unowned self] in app.music.stop() }),
            Control(id: "next", rect: CGRect(x: 108, y: 88, width: 22, height: 18), kind: .button { [unowned self] in app.music.next() }),
            Control(id: "eject", rect: CGRect(x: 136, y: 89, width: 22, height: 16), kind: .press { [unowned self] e, _ in
                pressed = "eject"
                redraw()
                app.showPlaylistPicker(in: view)
                pressed = nil
                redraw()
            }),
            Control(id: "shuffle", rect: CGRect(x: 164, y: 89, width: 47, height: 15), kind: .button { [unowned self] in app.music.setShuffle(!state.shuffle) }),
            Control(id: "repeat", rect: CGRect(x: 210, y: 89, width: 28, height: 15), kind: .button { [unowned self] in app.music.setRepeat(state.repeatMode == .off ? .all : .off) }),
            Control(id: "about", rect: CGRect(x: 253, y: 91, width: 13, height: 15), kind: .button { [unowned self] in app.showAbout() }),
        ]
        if hasTrack {
            list.append(Control(id: "position", rect: CGRect(x: 16, y: 72, width: 248, height: 10), kind: .drag { [unowned self] p, ph in seek(p.x - 16 - 14.5, range: 219, phase: ph) }))
        }
        if let action = app.marqueeAction {
            list.append(Control(id: "marquee", rect: CGRect(x: 111, y: 24, width: 154, height: 12), kind: .button(action)))
        }
        return list
    }

    private func popMenu(_ menu: NSMenu, id: String, event: NSEvent) {
        pressed = id
        redraw()
        NSMenu.popUpContextMenu(menu, with: event, for: view)
        pressed = nil
        redraw()
    }

    private func seek(_ x: CGFloat, range: CGFloat, phase: DragPhase) {
        guard let d = state.track?.duration, d > 0 else { return }
        let f = Double(max(0, min(1, x / range)))
        switch phase {
        case .began, .moved:
            seekFraction = f
            app.flash(String(format: "Seek to: %@/%@ (%d%%)", Self.clock(f * d), Self.clock(d), Int(f * 100)))
        case .ended:
            seekFraction = nil
            heldSeek = f * d
            seekHoldUntil = now + 1.5
            app.music.seek(to: f * d)
            app.clearFlash()
        }
    }

    /// Volume from a slider here or in the shaded equalizer: shown at once, sent to Music at most ~16 times a second.
    func dragVolume(to v: Int, _ phase: DragPhase) {
        volumeDrag = phase == .ended ? nil : v
        app.pendingVolume = v
        volumeHoldUntil = now + 1.5
        app.flash("Volume: \(v)%")
        if phase == .ended || now - lastVolumeSend > 0.06 {
            lastVolumeSend = now
            app.music.setVolume(v)
        }
        if phase == .ended { app.clearFlash(after: 1) }
        if app.settings.eqShade { app.equalizerWindow?.redraw() }
    }

    override func doubleClicked(at p: CGPoint) {
        if p.y < 14 { app.toggleShade() }
    }

    override func scrollWheel(_ event: NSEvent) {
        let delta = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.25 : 2)
        guard abs(delta) >= 0.5 else { return }
        app.nudgeVolume(Int(delta.rounded()))
    }

    static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
