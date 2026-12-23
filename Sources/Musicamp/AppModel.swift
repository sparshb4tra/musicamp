import AppKit
import QuartzCore

/// Owns the skin, the Music connection, the audio engine (visualizer and equalizer) and the three Winamp windows.
final class AppModel: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    let settings: Settings
    let music = MusicController()
    let engine = AudioEngine()
    let analyzer = Analyzer()
    let catalog = SkinCatalog()
    private(set) var baseSkin: Skin!
    private(set) var skin: Skin!
    lazy var windows = WindowManager(app: self)
    private(set) var mainWindow: MainWindow?
    private(set) var equalizerWindow: EqualizerWindow?
    private(set) var playlistWindow: PlaylistWindow?
    private(set) var eq = EQSettings()

    var pendingVolume = 50
    private(set) var marqueeStep = 0
    private var lastMarqueeText = ""
    private var lastStep: TimeInterval = 0
    private var flashText: String?
    private var flashUntil: TimeInterval = 0
    private var flashAction: (() -> Void)?
    private var displayLink: CADisplayLink?
    private var lastTick: TimeInterval = 0
    private var lastMainSignature: [Int] = []
    private var lastPlaylistSecond = -1
    private var lastShownState = MusicState()
    private var lastEngineCheck: TimeInterval = 0
    private var playingSince: TimeInterval?
    private var idleSince: TimeInterval?
    private var engineRetryAt: TimeInterval = 0
    /// The tap delivered only silence while Music played: Music gets its own output back until the tap hears something.
    private var silentFallback = false
    private var warnedAboutAudio = false
    private var warnedAboutMusicEQ = false
    private var songEQTrack = ""
    private var zoomBeforeActualSize: CGFloat = 2
    private var browser: SkinBrowserController?
    private var visBackground: (Skin, CGImage)?
    private var textColors: (Skin, CGColor, CGColor)?

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private static let rendering = CommandLine.arguments.contains("--render")
    private static let renderSuite = (Bundle.main.bundleIdentifier ?? "Musicamp") + ".render"

    /// My Skins: files the user added. They stay until the user removes them.
    static var skinsFolder: URL { supportFolder("Skins") }
    /// Skin Museum downloads, kept apart from My Skins and trimmed to the 100 used most recently.
    static var museumFolder: URL { supportFolder("Museum") }

    private static func supportFolder(_ name: String) -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Musicamp", isDirectory: true).appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    override init() {
        // `--render` must never touch the user's settings.
        if Self.rendering, let scratch = UserDefaults(suiteName: Self.renderSuite) {
            scratch.removePersistentDomain(forName: Self.renderSuite)
            settings = Settings(defaults: scratch)
        } else {
            settings = Settings(defaults: .standard)
        }
        super.init()
    }

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard loadBaseSkin() else {
            alert("Musicamp can't find its default skin", "The app bundle is missing base-2.91.wsz. Rebuild it with scripts/build-app.sh.")
            NSApp.terminate(nil)
            return
        }
        skin = baseSkin
        if let path = settings.skinPath {
            if let s = try? Skin.load(url: URL(fileURLWithPath: path), fallback: baseSkin) { skin = s } else { settings.skinPath = nil } // Deleted or unreadable.
        }

        if Self.rendering, let i = CommandLine.arguments.firstIndex(of: "--render"), CommandLine.arguments.count > i + 2 {
            renderSnapshots(skinPath: CommandLine.arguments[i + 1], outDir: CommandLine.arguments[i + 2])
            exit(0)
        }

        settings.zoom = settings.zoom // Keeps the first-launch size from changing with the screen.
        eq = settings.equalizer
        engine.dsp.set(eq.params(balance: settings.balance))

        NSApp.mainMenu = buildMainMenu()
        let main = MainWindow(app: self)
        mainWindow = main
        equalizerWindow = EqualizerWindow(app: self)
        playlistWindow = PlaylistWindow(app: self)
        layoutWindows()
        applyWindowLevel()

        music.onState.append { [weak self] state in self?.musicChanged(state) }
        music.onPlaylist.append { [weak self] _ in
            self?.playlistWindow?.playlistChanged()
            self?.redrawAll()
        }
        music.start()
        catalog.refreshIfStale()

        let link = main.view.displayLink(target: self, selector: #selector(tick(_:)))
        // The visualizer moves in whole pixels at ~40 steps a second; ProMotion's 120 Hz would add cost, not motion.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        displayLink = link
        NSApp.activate(ignoringOtherApps: true)
        main.window.makeKeyAndOrderFront(nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        engine.stop()
        windows.all.forEach { settings.saveFrame(of: $0) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        mainWindow?.window.makeKeyAndOrderFront(nil)
        return true
    }

    /// A pinned player stays on screen even through Hide or Hide Others.
    func applicationDidHide(_ notification: Notification) {
        if settings.pinned { NSApp.unhideWithoutActivation() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let url = urls.first { importSkin(at: url) }
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(item(music.state.playState == .playing ? "Pause" : "Play", #selector(menuPlayPause)))
        menu.addItem(item("Next", #selector(menuNext)))
        menu.addItem(item("Previous", #selector(menuPrevious)))
        menu.addItem(.separator())
        menu.addItem(item("Random Skin", #selector(menuRandomSkin)))
        menu.addItem(item("Pin in Place", #selector(menuTogglePinned), state: settings.pinned))
        return menu
    }

    private func loadBaseSkin() -> Bool {
        guard let url = Bundle.main.url(forResource: "base-2.91", withExtension: "wsz"), let s = try? Skin.load(url: url, fallback: nil) else { return false }
        baseSkin = s
        return true
    }

    /// Main window first; the equalizer and playlist dock below it unless they were moved before.
    private func layoutWindows() {
        guard let main = mainWindow, let eq = equalizerWindow, let pl = playlistWindow else { return }
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let stackHeight = (main.baseSize.height + eq.baseSize.height + pl.baseSize.height) * main.zoom
        let centered = NSPoint(x: screen.midX - 137.5 * main.zoom, y: min(screen.maxY, screen.midY + stackHeight / 2))
        main.window.setFrameTopLeftPoint(settings.topLeft(of: main) ?? centered)
        eq.window.setFrameTopLeftPoint(settings.topLeft(of: eq) ?? NSPoint(x: main.window.frame.minX, y: main.window.frame.minY))
        pl.window.setFrameTopLeftPoint(settings.topLeft(of: pl) ?? NSPoint(x: main.window.frame.minX, y: eq.window.frame.minY))
        main.window.orderFront(nil)
        if settings.equalizerVisible { eq.window.orderFront(nil) }
        if settings.playlistVisible { pl.window.orderFront(nil) }
        windows.fitOnScreen()
    }

    // MARK: Music & audio

    private func musicChanged(_ state: MusicState) {
        if state.playState == .playing { playingSince = playingSince ?? now } else { playingSince = nil }
        if eq.auto, let id = state.track?.persistentID, id != songEQTrack {
            songEQTrack = id
            applySongEQ()
        }
        updateEngine()
        playlistWindow?.trackChanged()
        // Every poll moves the position, which tick() already draws; redraw everything only when something else changed.
        var shown = state
        (shown.position, shown.positionAt) = (0, 0)
        if shown != lastShownState {
            lastShownState = shown
            redrawAll()
        }
    }

    private var wantsProcessing: Bool { (eq.enabled || settings.balance != 0) && !silentFallback }

    /// Runs the audio engine while Music plays and the visualizer or the EQ needs it. It keeps running for 20 s into a
    /// pause, so resuming never lets a moment of unequalized audio through.
    func updateEngine() {
        let s = music.state
        let needed = s.running && (settings.visMode != .off || eq.enabled || settings.balance != 0)
        let playing = s.playState == .playing
        if playing { idleSince = nil } else if engine.isRunning, idleSince == nil { idleSince = now }
        let keep = needed && (playing || (engine.isRunning && now - (idleSince ?? now) < 20))
        guard keep else {
            if engine.isRunning { engine.stop() }
            idleSince = nil
            return
        }
        let processing = wantsProcessing
        if !engine.isRunning {
            guard now >= engineRetryAt else { return }
            do {
                try engine.start(processing: processing)
                musicLog.notice("audio engine started at \(self.engine.sampleRate) Hz, processing \(processing)")
            } catch {
                engineRetryAt = now + 15
                musicLog.error("audio engine failed: \(String(describing: error), privacy: .public)")
            }
        } else if engine.isProcessing != processing {
            do {
                try engine.setProcessing(processing)
                musicLog.notice("processing \(processing)")
            } catch {
                engineRetryAt = now + 15
                musicLog.error("audio engine failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    var visIsLive: Bool { engine.isRunning && now - engine.ring.lastSignal < 0.5 }

    @objc private func tick(_ link: CADisplayLink) {
        let t = now
        let dt = lastTick == 0 ? 1.0 / 60 : t - lastTick
        lastTick = t

        let text = marqueeText
        if text != lastMarqueeText {
            lastMarqueeText = text
            marqueeStep = 0
            lastStep = t
        } else if t - lastStep >= 0.22 {
            marqueeStep += 1
            lastStep = t
        }

        let playing = music.state.playState == .playing
        analyzer.update(ring: engine.ring, sampleRate: engine.sampleRate, dt: dt, live: playing && visIsLive)
        if t - lastEngineCheck > 1 {
            lastEngineCheck = t
            checkTapHealth(playing: playing)
            updateEngine()
        }

        guard let main = mainWindow else { return }
        if playing || analyzer.bars.contains(where: { $0 > 0 }) || analyzer.peaks.contains(where: { $0 > 0 }) { main.redrawVisualizer() }
        let signature = main.timeSignature
        if signature != lastMainSignature {
            lastMainSignature = signature
            main.redraw()
        }
        let second = Int(main.displayedPosition())
        if settings.playlistVisible, second != lastPlaylistSecond {
            lastPlaylistSecond = second
            playlistWindow?.redraw()
        }
    }

    /// Digital silence from a running tap while Music plays almost always means the audio-recording permission is off.
    /// Never leave Music muted on top of that: hand its output back, and take over again once the tap hears sound.
    private func checkTapHealth(playing: Bool) {
        let t = now
        let silentFor = t - max(engine.ring.lastSignal, playingSince ?? t)
        if silentFallback, engine.isRunning, t - engine.ring.lastSignal < 1 {
            silentFallback = false
            musicLog.notice("tap hears audio again; equalizer back on")
        }
        guard playing, engine.isRunning, silentFor > 4 else { return }
        if engine.isProcessing, !silentFallback {
            silentFallback = true
            musicLog.error("tap is silent; giving Music its own output back")
        }
        if !warnedAboutAudio {
            warnedAboutAudio = true
            flash("Musicamp needs audio recording permission for the EQ and visualizer. Click here.", seconds: 10) {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!)
            }
        }
    }

    // MARK: Equalizer & balance

    func updateEQ(_ change: (inout EQSettings) -> Void) {
        var next = eq
        change(&next)
        guard next != eq else { return }
        let turnedOn = next.enabled && !eq.enabled
        eq = next
        settings.equalizer = next
        engine.dsp.set(next.params(balance: settings.balance))
        updateEngine()
        equalizerWindow?.redraw()
        if turnedOn { warnAboutMusicEQ() }
    }

    func setBalance(_ balance: Int) {
        guard balance != settings.balance else { return }
        settings.balance = balance
        engine.dsp.set(eq.params(balance: balance))
        updateEngine()
        mainWindow?.redraw()
        if settings.eqShade { equalizerWindow?.redraw() }
    }

    /// Balance from a slider in the main window or the shaded equalizer; snaps to center near the middle.
    func dragBalance(to value: Int, _ phase: DragPhase) {
        let b = abs(value) < 10 ? 0 : max(-100, min(100, value))
        setBalance(b)
        flash(b == 0 ? "Balance: Center" : "Balance: \(abs(b))% \(b < 0 ? "Left" : "Right")")
        if phase == .ended { clearFlash(after: 1) }
    }

    /// AUTO: a song with its own EQ preset in Music (Get Info > Options) loads Musicamp's curve of the same name.
    func applySongEQ() {
        guard let name = music.state.track?.trackEQ, !name.isEmpty, let preset = EQPreset.named(name) else { return }
        updateEQ { eq in
            eq.apply(preset)
            eq.enabled = true
        }
        flash("EQ: \(preset.name) (from song)", seconds: 2)
    }

    /// Music's own EQ would stack on top of Musicamp's.
    private func warnAboutMusicEQ() {
        let music = EQPreset.musicOwnEQ
        guard !warnedAboutMusicEQ, music.on else { return }
        warnedAboutMusicEQ = true
        flash("Tip: Music's own EQ\(music.preset.map { " (\($0))" } ?? "") is also on. Turn it off in Music > Window > Equalizer", seconds: 8)
    }

    // MARK: Visualizer

    func drawVisualizer(_ c: Canvas, at o: CGPoint) {
        if visBackground?.0 !== skin, let img = makeVisBackground() { visBackground = (skin, img) }
        if let bg = visBackground?.1 { c.blit(bg, in: CGRect(x: o.x, y: o.y, width: 76, height: 16)) }
        let colors = skin.visColors
        switch settings.visMode {
        case .spectrum:
            for i in 0..<Analyzer.barCount {
                let x = o.x + CGFloat(i * 4)
                let h = Int(analyzer.bars[i].rounded())
                if h > 0 {
                    for r in (16 - h)..<16 { c.fill(CGRect(x: x, y: o.y + CGFloat(r), width: 3, height: 1), colors[2 + r]) }
                }
                let p = Int(analyzer.peaks[i].rounded())
                if p > 0 { c.fill(CGRect(x: x, y: o.y + CGFloat(16 - p), width: 3, height: 1), colors[23]) }
            }
        case .oscilloscope:
            guard analyzer.hasScope, music.state.playState == .playing else { return }
            var prev = analyzer.scope[0]
            for x in 0..<Analyzer.scopeWidth {
                let y = analyzer.scope[x]
                let top = min(prev, y), height = abs(prev - y) + 1
                c.fill(CGRect(x: o.x + CGFloat(x), y: o.y + CGFloat(top), width: 1, height: CGFloat(height)), colors[18 + min(4, abs(y - 8) / 2)])
                prev = y
            }
        case .off:
            break
        }
    }

    /// Color 0 with color-1 dots on every other pixel of every other row, as in Winamp.
    private func makeVisBackground() -> CGImage? {
        guard let c = Canvas(size: CGSize(width: 76, height: 16), scale: 1, skin: skin) else { return nil }
        c.fill(CGRect(x: 0, y: 0, width: 76, height: 16), skin.visColors[0])
        for y in stride(from: 1, to: 16, by: 2) {
            for x in stride(from: 0, to: 76, by: 2) { c.fill(CGRect(x: x, y: y, width: 1, height: 1), skin.visColors[1]) }
        }
        return c.makeImage()
    }

    func cycleVisualizer() {
        settings.visMode = Settings.VisMode(rawValue: (settings.visMode.rawValue + 1) % 3) ?? .spectrum
        updateEngine()
        mainWindow?.redraw()
    }

    // MARK: Marquee

    var marqueeText: String {
        if let f = flashText, now < flashUntil { return f }
        let s = music.state
        if !s.running { return "Musicamp - Music isn't running. Press play to start it." }
        if s.permission == .denied { return "Musicamp isn't allowed to control Music. Click here to allow it." }
        guard let t = s.track else { return "Musicamp - nothing playing" }
        let number = music.playlist.persistentIDs.firstIndex(of: t.persistentID).map { "\($0 + 1). " } ?? ""
        let artist = t.artist.isEmpty ? "" : "\(t.artist) - "
        return "\(number)\(artist)\(t.title) (\(MainWindow.clock(t.duration)))"
    }

    var marqueeAction: (() -> Void)? {
        if flashText != nil, now < flashUntil { return flashAction }
        if music.state.running, music.state.permission == .denied {
            return { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!) }
        }
        return nil
    }

    func flash(_ text: String, seconds: TimeInterval = 30, action: (() -> Void)? = nil) {
        flashText = text
        flashUntil = now + seconds
        flashAction = action
        mainWindow?.redraw()
    }

    func clearFlash(after delay: TimeInterval = 0) {
        flashUntil = min(flashUntil, now + delay)
        if delay == 0 { flashText = nil }
    }

    func isGlyphable(_ text: String) -> Bool { text.allSatisfy(Glyphs.supports) }

    /// Titles text.bmp can't spell (CJK, emoji...) are drawn with a system font in the skin's text colors. Text too long
    /// for the rect scrolls with the marquee, unless `scrolls` is false.
    func drawSystemMarquee(_ c: Canvas, text: String, in rect: CGRect, scrolls: Bool = true) {
        if textColors?.0 !== skin { textColors = (skin, sampleTextColors().0, sampleTextColors().1) }
        guard let (_, fg, bg) = textColors else { return }
        c.fill(rect, bg)
        let font = NSFont.boldSystemFont(ofSize: 7)
        let width = Canvas.textWidth(text, font: font)
        c.ctx.saveGState()
        c.ctx.clip(to: rect)
        if width <= rect.width || !scrolls {
            c.systemText(text, in: rect, font: font, color: fg)
        } else {
            let span = width + 24
            let offset = (CGFloat(marqueeStep) * 5).truncatingRemainder(dividingBy: span)
            for x in [rect.minX - offset, rect.minX - offset + span] {
                c.systemText(text, in: CGRect(x: x, y: rect.minY, width: width + 4, height: rect.height), font: font, color: fg)
            }
        }
        c.ctx.restoreGState()
    }

    private func sampleTextColors() -> (CGColor, CGColor) {
        let bg = skin.pixel(.text, 151, 2) ?? CGColor(gray: 0, alpha: 1)
        var best: (CGFloat, CGColor) = (-1, CGColor(srgbRed: 0, green: 0.9, blue: 0, alpha: 1))
        let b = bg.components ?? [0, 0, 0]
        for y in 0..<6 {
            for x in 0..<130 {
                guard let p = skin.pixel(.text, x, y), let c = p.components else { continue }
                let d = abs(c[0] - b[0]) + abs(c[1] - b[1]) + abs(c[2] - b[2])
                if d > best.0 { best = (d, p) }
            }
        }
        return (best.1, bg)
    }

    // MARK: Actions

    /// Like Winamp, Play restarts a playing song. With nothing queued, Music ignores Play, so (as Winamp opens a file
    /// when its playlist is empty) the playlist picker opens instead.
    func play() {
        switch music.state.playState {
        case .playing: music.seek(to: 0)
        case .paused, .stopped:
            music.play()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self, self.music.isRunning, self.music.state.playState != .playing, self.music.state.track == nil,
                      let view = self.mainWindow?.view else { return }
                self.showPlaylistPicker(in: view)
            }
        }
    }

    func nudgeVolume(_ delta: Int) {
        let v = max(0, min(100, (mainWindow?.displayedVolume ?? music.state.volume) + delta))
        pendingVolume = v
        music.setVolume(v)
        flash("Volume: \(v)%")
        clearFlash(after: 1)
        if settings.eqShade { equalizerWindow?.redraw() }
    }

    func handleKey(_ e: NSEvent) -> Bool {
        guard !e.modifierFlags.contains(.command) else { return false }
        switch e.charactersIgnoringModifiers?.lowercased() {
        case "z": music.previous()
        case "x": play()
        case "c": music.playPause()
        case "v": music.stop()
        case "b": music.next()
        case " ": music.playPause()
        default:
            let pos = mainWindow?.displayedPosition() ?? 0
            switch e.keyCode {
            case 123: music.seek(to: pos - 5)
            case 124: music.seek(to: pos + 5)
            case 125: nudgeVolume(-2)
            case 126: nudgeVolume(2)
            default: return false
            }
        }
        return true
    }

    /// The clutter bar's "I": album, year, genre and format of the playing song.
    func showTrackInfo() {
        guard let t = music.state.track else {
            flash("Nothing playing", seconds: 1.5)
            return
        }
        var parts: [String] = []
        if !t.album.isEmpty { parts.append(t.year > 0 ? "\(t.album) (\(t.year))" : t.album) }
        if !t.genre.isEmpty { parts.append(t.genre) }
        if !t.kind.isEmpty { parts.append(t.kind) }
        if t.sampleRate > 0 { parts.append(String(format: "%.1f kHz", Double(t.sampleRate) / 1000)) }
        if t.favorited { parts.append("Favorite") }
        flash(parts.isEmpty ? t.title : parts.joined(separator: " - "), seconds: 8)
    }

    /// Eject and LIST: pick one of your playlists to play.
    func showPlaylistPicker(in view: NSView) {
        func popUp(_ menu: NSMenu) {
            guard let window = view.window else { return }
            menu.popUp(positioning: nil, at: view.convert(window.mouseLocationOutsideOfEventStream, from: nil), in: view)
        }
        guard music.isRunning else {
            let menu = NSMenu()
            menu.addItem(item("Open Music", #selector(menuShowMusic)))
            popUp(menu)
            return
        }
        music.fetchPlaylists { [weak self] refs in
            guard let self else { return }
            let menu = NSMenu()
            for ref in refs {
                let i = self.item(ref.name, #selector(self.menuPlayPlaylist(_:)), state: ref.id == self.music.playlist.id)
                i.tag = ref.id
                menu.addItem(i)
            }
            if !refs.isEmpty { menu.addItem(.separator()) }
            menu.addItem(self.item("Show Music", #selector(self.menuShowMusic)))
            popUp(menu)
        }
    }

    func toggleEqualizer() { setVisible(equalizerWindow, !settings.equalizerVisible) { settings.equalizerVisible = $0 } }
    func togglePlaylist() { setVisible(playlistWindow, !settings.playlistVisible) { settings.playlistVisible = $0 } }

    private func setVisible(_ w: WinampWindow?, _ visible: Bool, store: (Bool) -> Void) {
        guard let w else { return }
        store(visible)
        if visible { w.window.orderFront(nil); w.redraw() } else { settings.saveFrame(of: w); w.window.orderOut(nil) }
        mainWindow?.redraw()
    }

    // MARK: Size, shade, pin

    static func zoomLabel(_ z: CGFloat) -> String { z == z.rounded() ? "\(Int(z))x" : String(format: "%.1fx", z) }

    func setZoom(_ zoom: CGFloat) {
        let z = max(Settings.zoomLevels[0], min(Settings.zoomLevels.last!, zoom))
        guard z != settings.zoom else { return }
        if settings.zoom > 1 { zoomBeforeActualSize = settings.zoom }
        windows.relayout {
            settings.zoom = z
            windows.all.forEach { $0.applySize() }
        }
        windows.fitOnScreen()
        flash("Size: \(Self.zoomLabel(z))", seconds: 1)
    }

    func stepZoom(_ direction: Int) {
        let levels = Settings.zoomLevels
        let i = levels.lastIndex { $0 <= settings.zoom } ?? 0
        setZoom(levels[max(0, min(levels.count - 1, i + direction))])
    }

    /// The clutter bar's "D": between actual size and the last bigger size.
    func toggleDoubleSize() { setZoom(settings.zoom > 1 ? 1 : zoomBeforeActualSize) }

    func toggleShade() {
        windows.relayout {
            settings.shade.toggle()
            mainWindow?.applySize()
        }
    }

    func toggleEqualizerShade() {
        windows.relayout {
            settings.eqShade.toggle()
            equalizerWindow?.applySize()
        }
    }

    func togglePlaylistShade() {
        windows.relayout {
            settings.playlistShade.toggle()
            playlistWindow?.applySize()
        }
    }

    func toggleAlwaysOnTop() {
        settings.alwaysOnTop.toggle()
        applyWindowLevel()
        mainWindow?.redraw()
    }

    func togglePinned() {
        settings.pinned.toggle()
        applyWindowLevel()
        flash(settings.pinned ? "Pinned: locked in place, on top, on every desktop" : "Unpinned", seconds: 2.5)
        redrawAll()
    }

    /// Pinned windows float above other apps, show on every desktop and in full-screen spaces, and stay put in Mission Control.
    private func applyWindowLevel() {
        let onTop = settings.alwaysOnTop || settings.pinned
        for w in windows.all {
            w.window.level = onTop ? .floating : .normal
            w.window.collectionBehavior = settings.pinned
                ? [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .participatesInCycle]
                : [.managed, .participatesInCycle]
        }
    }

    func hideWindows() {
        guard !settings.pinned else {
            flash("Pinned. Unpin to hide.", seconds: 1.5)
            return
        }
        NSApp.hide(nil)
    }

    func redrawAll() { windows.all.forEach { $0.redraw() } }

    func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        let body: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]
        let credits = NSMutableAttributedString()
        func add(_ text: String, link: String? = nil) {
            var attributes = body
            if let link { attributes[.link] = URL(string: link) }
            credits.append(NSAttributedString(string: text, attributes: attributes))
        }
        add("Winamp skins for the Apple Music app.\n\nInspired by Niv Herzberg's ")
        add("Spotamp", link: "https://spotamp.app")
        add(". Skins come from the ")
        add("Winamp Skin Museum", link: "https://skins.webamp.org")
        add(" and sprite layouts follow ")
        add("Webamp", link: "https://github.com/captbaritone/webamp")
        add(" (MIT), both by Jordan Eldredge. Skins are their artists' work. The base skin is Nullsoft's Winamp 2.91 skin.\n\n")
        add("Not affiliated with Apple, Winamp, Spotify, Spotamp, Webamp or the Winamp Skin Museum.\n\n")
        add("Licenses", link: "https://github.com/sparshb4tra/musicamp/blob/main/THIRD_PARTY_NOTICES.md")
        add("  ·  ")
        add("github.com/sparshb4tra/musicamp", link: "https://github.com/sparshb4tra/musicamp")
        let centered = NSMutableParagraphStyle()
        centered.alignment = .center
        credits.addAttribute(.paragraphStyle, value: centered, range: NSRange(location: 0, length: credits.length))
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    // MARK: Skins

    /// Bumped by every skin change the user asks for, so a slower download can't replace a later choice.
    private var skinRequest = 0

    /// Copies a skin into My Skins and applies it. If the copy fails, the skin is applied from where it is and the
    /// result is false.
    @discardableResult
    func importSkin(at url: URL) -> Bool {
        do {
            applySkin(at: try copyToMySkins(url))
            return true
        } catch {
            applySkin(at: url)
            flash("Couldn't copy it to My Skins", seconds: 3)
            return false
        }
    }

    /// The skin's copy in My Skins: an identical file already there, or a new copy, numbered if the name is taken.
    private func copyToMySkins(_ url: URL) throws -> URL {
        guard url.deletingLastPathComponent().standardizedFileURL != Self.skinsFolder.standardizedFileURL else { return url }
        // My Skins lists .wsz and .zip files. A few museum skins are zips named .wal, so those are saved as .wsz.
        let ext = ["wsz", "zip"].contains(url.pathExtension.lowercased()) ? url.pathExtension : "wsz"
        let stem = url.deletingPathExtension().lastPathComponent, hash = catalog.md5(ofLocal: url)
        var n = 1
        while true {
            let candidate = Self.skinsFolder.appendingPathComponent(n == 1 ? "\(stem).\(ext)" : "\(stem) \(n).\(ext)")
            if !FileManager.default.fileExists(atPath: candidate.path) {
                try FileManager.default.copyItem(at: url, to: candidate)
                return candidate
            }
            if hash != nil, catalog.md5(ofLocal: candidate) == hash { return candidate }
            n += 1
        }
    }

    /// nil means the base skin.
    func applySkin(at url: URL?) {
        skinRequest += 1
        guard let url else { show(baseSkin, from: nil); return }
        do { show(try Skin.load(url: url, fallback: baseSkin), from: url) } catch { alert("Couldn't load that skin", error.localizedDescription) }
    }

    private func show(_ newSkin: Skin, from url: URL?) {
        skin = newSkin
        settings.skinPath = url?.path
        if let url, SkinMuseum.isMuseumDownload(url) {
            SkinMuseum.markUsed(url)
            settings.recentSkins = Array(([url.path] + settings.recentSkins.filter { $0 != url.path }).prefix(8))
        }
        redrawAll()
        flash(SkinCatalog.displayName(newSkin.name), seconds: 2)
        let md5 = currentSkinMD5
        if let browser { MainActor.assumeIsolated { browser.skinChanged(to: md5) } }
    }

    /// Downloads a Skin Museum skin and applies it, unless the user picks another skin first. The pick counts from
    /// this call, not from when the download starts, so picks made in a row (or key presses queued up) stay in order.
    /// `keep` also copies it into My Skins, which happens either way.
    @discardableResult
    func loadMuseumSkin(_ s: MuseumSkin, keep: Bool = false) -> Task<Void, Never> {
        if s.md5 == SkinCatalog.baseMD5 { applySkin(at: nil); return Task {} }
        skinRequest += 1
        let request = skinRequest
        pendingMuseumSkin = (request, s.md5, s.nsfw == true)
        flash("Loading \(s.name)...", seconds: 15)
        return Task { @MainActor in
            do {
                var url = try await SkinMuseum.download(s, sparing: skinsInUse)
                if keep {
                    do { url = try copyToMySkins(url) } catch {
                        flash("Couldn't copy it to My Skins", seconds: 3)
                        return
                    }
                }
                guard request == skinRequest else { return }
                applySkin(at: url)
                if keep { flash("Added to My Skins", seconds: 2) }
            } catch {
                if request == skinRequest { flash("Couldn't download \(s.name)", seconds: 3) }
            }
        }
    }

    /// The museum skin the latest pick is downloading, so Next / Previous carry on from it before it shows. If the
    /// download fails it stays, so the next press moves past that skin instead of trying it again.
    private var pendingMuseumSkin: (request: Int, md5: String, nsfw: Bool)?

    /// Museum downloads that pruning must keep: the skin on screen and the next random one.
    private var skinsInUse: [URL] { [settings.skinPath.map { URL(fileURLWithPath: $0) }, upcomingReady?.0].compactMap { $0 } }

    /// The museum's MD5 for the skin on screen: its name for the base skin and museum downloads, hashed for the rest.
    var currentSkinMD5: String? {
        guard let path = settings.skinPath else { return SkinCatalog.baseMD5 }
        let url = URL(fileURLWithPath: path)
        return SkinMuseum.isMuseumDownload(url) ? url.deletingLastPathComponent().lastPathComponent : catalog.md5(ofLocal: url)
    }

    var librarySkins: [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.skinsFolder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { ["wsz", "zip"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Museum skins applied lately that aren't in My Skins, newest first.
    private var recentMuseumSkins: [URL] {
        let mine = Set(librarySkins.compactMap { catalog.md5(ofLocal: $0) })
        return settings.recentSkins.map { URL(fileURLWithPath: $0) }.filter {
            FileManager.default.fileExists(atPath: $0.path) && !mine.contains($0.deletingLastPathComponent().lastPathComponent)
        }
    }

    /// Copies the museum skin on screen into My Skins.
    func keepCurrentSkin() {
        guard let path = settings.skinPath, SkinMuseum.isMuseumDownload(URL(fileURLWithPath: path)) else { return }
        if importSkin(at: URL(fileURLWithPath: path)) { flash("Added to My Skins", seconds: 2) }
    }

    private enum SkinChoice {
        case base, local(URL, md5: String?), museum(MuseumSkin)
        var md5: String? {
            switch self {
            case .base: SkinCatalog.baseMD5
            case .local(_, let md5): md5
            case .museum(let s): s.md5
            }
        }
    }

    /// Base skin, then My Skins, then the museum's top picks not already in My Skins.
    private var skinChoices: [SkinChoice] {
        let local = librarySkins.map { ($0, catalog.md5(ofLocal: $0)) }
        let mine = Set(local.compactMap(\.1))
        let museum = catalog.top.filter { $0.md5 != SkinCatalog.baseMD5 && !mine.contains($0.md5) }
        return [.base] + local.map { SkinChoice.local($0, md5: $1) } + museum.map(SkinChoice.museum)
    }

    /// Next / Previous Skin walk the skin choices, then every other skin in the bundled museum list in the museum's
    /// order (NSFW-flagged ones only when shown), then wrap around.
    func cycleSkin(_ direction: Int) {
        let head = skinChoices, index = MuseumIndex.bundled
        let pending = pendingMuseumSkin.flatMap { $0.request == skinRequest ? $0.md5 : nil }
        let md5 = pending ?? currentSkinMD5
        let byPath = head.firstIndex { choice in
            switch choice {
            case .base: settings.skinPath == nil
            case .local(let url, _): settings.skinPath == url.path
            case .museum: false
            }
        }
        let position = (pending == nil ? byPath : nil) ?? head.firstIndex { $0.md5 == md5 }

        let inHead = Set(head.compactMap(\.md5)), nsfw = settings.showNSFWSkins
        let lastRank = (index?.rankCount ?? 0) - 1
        /// The first skin in the museum list from `rank` on, stepping by `step`, that the choices don't already hold.
        func listed(from rank: Int, step: Int) -> SkinChoice? {
            guard let index else { return nil }
            for r in stride(from: rank, through: step > 0 ? lastRank : 0, by: step) {
                if let e = index.entry(rank: r), nsfw || !e.nsfw, !inHead.contains(e.md5) { return .museum(e.skin) }
            }
            return nil
        }
        let target: SkinChoice?
        if let i = position, head.indices.contains(i + direction) {
            target = head[i + direction]
        } else if position != nil {
            target = direction > 0 ? listed(from: 0, step: 1) : listed(from: lastRank, step: -1)
        } else if let rank = md5.flatMap({ index?.rank(of: $0) }) {
            target = listed(from: rank + direction, step: direction)
        } else {
            // From a skin in neither list, Next starts at the beginning and Previous at the end.
            target = direction > 0 ? nil : listed(from: lastRank, step: -1)
        }
        switch target ?? (direction > 0 ? head[0] : head[head.count - 1]) {
        case .base: applySkin(at: nil)
        case .local(let url, _): applySkin(at: url)
        case .museum(let s): loadMuseumSkin(s)
        }
    }

    // MARK: Random skin

    /// The next random skin, already downloaded and decoded, so Random Skin switches at once.
    private var upcomingSkin: Task<(URL, Skin)?, Never>?
    private var upcomingReady: (URL, Skin)?
    /// The request of a Random Skin still downloading.
    private var randomPending: Int?

    /// Any skin in the Skin Museum, each equally likely (NSFW-flagged ones only when the browser's NSFW box is ticked).
    func randomSkin() {
        skinRequest += 1
        let request = skinRequest
        if let (url, next) = upcomingReady {
            upcomingReady = nil
            upcomingSkin = nil
            if FileManager.default.fileExists(atPath: url.path) {
                show(next, from: url)
                prepareRandomSkin()
                return
            }
        }
        flash("Finding a random skin...", seconds: 20)
        randomPending = request
        let pending = upcomingSkin ?? Task { @MainActor in await self.drawRandomSkin() }
        upcomingSkin = nil
        Task { @MainActor in
            let result = await pending.value
            guard request == skinRequest else { return }
            randomPending = nil
            if let (url, next) = result {
                show(next, from: url)
            } else if let url = librarySkins.filter({ $0.path != settings.skinPath }).randomElement() {
                applySkin(at: url) // Offline: one of My Skins.
            } else {
                flash("Couldn't reach the Skin Museum", seconds: 3)
                return
            }
            prepareRandomSkin()
        }
    }

    private func prepareRandomSkin() {
        guard upcomingSkin == nil, upcomingReady == nil else { return }
        let task = Task { @MainActor in await self.drawRandomSkin() }
        upcomingSkin = task
        Task { @MainActor in
            let result = await task.value
            guard upcomingSkin == task else { return }
            upcomingReady = result
            if result == nil { upcomingSkin = nil }
        }
    }

    /// Picks, downloads and decodes a museum skin, drawing again when one won't load.
    @MainActor
    private func drawRandomSkin() async -> (URL, Skin)? {
        if catalog.total == 0, await !catalog.refresh() { return nil }
        let base: Skin = baseSkin
        for _ in 0..<4 {
            guard let pick = try? await SkinMuseum.random(total: catalog.total, nsfw: settings.showNSFWSkins) else { return nil }
            guard pick.md5 != currentSkinMD5, let url = try? await SkinMuseum.download(pick, sparing: skinsInUse) else { continue }
            if let loaded = await Task.detached(operation: { try? Skin.load(url: url, fallback: base) }).value { return (url, loaded) }
        }
        return nil
    }

    func setShowNSFWSkins(_ on: Bool) {
        guard settings.showNSFWSkins != on else { return }
        settings.showNSFWSkins = on
        upcomingSkin = nil // Drawn under the old setting.
        upcomingReady = nil
        guard !on else { return }
        if randomPending == skinRequest {
            randomSkin() // The random pick on its way may be NSFW: draw again.
        } else if let pending = pendingMuseumSkin, pending.request == skinRequest, pending.nsfw {
            skinRequest += 1 // A flagged skin still downloading: don't show it.
            flash(SkinCatalog.displayName(skin.name), seconds: 2)
        }
    }

    func showSkinBrowser() {
        if browser == nil { browser = MainActor.assumeIsolated { SkinBrowserController(app: self) } }
        let md5 = currentSkinMD5
        if let browser { MainActor.assumeIsolated { browser.show(current: md5) } }
    }

    @objc func openSkinFile(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "wsz")!, .zip]
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url { importSkin(at: url) }
    }

    // MARK: Menus

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(submenu("Skins", makeSkinsMenu()))
        menu.addItem(item("Random Skin", #selector(menuRandomSkin), key: "r"))
        menu.addItem(.separator())
        menu.addItem(submenu("Size", makeSizeMenu()))
        menu.addItem(submenu("Visualizer", makeVisualizerMenu()))
        menu.addItem(.separator())
        menu.addItem(item("Equalizer", #selector(menuToggleEqualizer), state: settings.equalizerVisible))
        menu.addItem(item("Playlist", #selector(menuTogglePlaylist), state: settings.playlistVisible))
        menu.addItem(item("Window Shade", #selector(menuToggleShade), state: settings.shade))
        menu.addItem(.separator())
        menu.addItem(item("Pin in Place", #selector(menuTogglePinned), state: settings.pinned))
        menu.addItem(item("Always on Top", #selector(menuToggleAlwaysOnTop), state: settings.alwaysOnTop || settings.pinned))
        menu.addItem(.separator())
        menu.addItem(item("Show Music", #selector(menuShowMusic)))
        menu.addItem(item("About Musicamp", #selector(menuAbout)))
        menu.addItem(item("Quit Musicamp", #selector(NSApplication.terminate(_:)), target: NSApp))
        return menu
    }

    func makeSkinsMenu() -> NSMenu {
        let menu = NSMenu()
        fillSkinsMenu(menu)
        return menu
    }

    private func fillSkinsMenu(_ menu: NSMenu) {
        if catalog.top.isEmpty { catalog.refreshIfStale() } // A first launch offline: try again.
        let current = currentSkinMD5
        menu.addItem(item("Random Skin", #selector(menuRandomSkin), key: "r"))
        menu.addItem(item("Browse Skins…", #selector(menuBrowse), key: "b"))

        menu.addItem(.sectionHeader(title: "My Skins"))
        let base = item("Base Skin (Winamp 2.91)", #selector(menuApplyLibrarySkin(_:)), state: settings.skinPath == nil)
        base.image = catalog.thumbnail(md5: SkinCatalog.baseMD5)
        menu.addItem(base)
        for url in librarySkins { menu.addItem(skinItem(url, md5: catalog.md5(ofLocal: url))) }

        let recent = recentMuseumSkins
        if !recent.isEmpty {
            menu.addItem(.sectionHeader(title: "Recent"))
            for url in recent { menu.addItem(skinItem(url, md5: url.deletingLastPathComponent().lastPathComponent)) }
        }
        if let path = settings.skinPath, SkinMuseum.isMuseumDownload(URL(fileURLWithPath: path)) {
            menu.addItem(item("Add Current Skin to My Skins", #selector(menuKeepSkin)))
        }
        menu.addItem(.separator())

        let museum = NSMenu()
        for s in catalog.top {
            let i = item(s.name, #selector(menuApplyMuseumSkin(_:)), state: s.md5 == current)
            i.representedObject = s
            i.image = catalog.thumbnail(md5: s.md5)
            museum.addItem(i)
        }
        if catalog.top.isEmpty { museum.addItem(NSMenuItem(title: "Loading the Skin Museum…", action: nil, keyEquivalent: "")) }
        menu.addItem(submenu("Skin Museum Top \(SkinCatalog.topCount)", museum))
        if let index = MuseumIndex.bundled { menu.addItem(allSkinsItem(index, current: current)) }
        menu.addItem(.separator())
        menu.addItem(item("Next Skin", #selector(menuNextSkin), key: "]"))
        menu.addItem(item("Previous Skin", #selector(menuPreviousSkin), key: "["))
        menu.addItem(.separator())
        menu.addItem(item("Open Skin File…", #selector(openSkinFile(_:)), key: "o"))
        menu.addItem(item("Show My Skins in Finder", #selector(menuShowSkinsFolder)))
    }

    /// Every skin in the bundled museum list, by first letter, in runs of up to 300 named after their first and last
    /// skin. Each submenu is built when it opens.
    private func allSkinsItem(_ index: MuseumIndex, current: String?) -> NSMenuItem {
        let nsfw = settings.showNSFWSkins
        let menu = NSMenu()
        for group in index.groups {
            let lines = nsfw ? group.lines : group.lines.filter { !index.isNSFW(line: $0) }
            guard !lines.isEmpty else { continue }
            menu.addItem(submenu(group.title, LazyMenu { [unowned self] letter in
                let runs = (lines.count + 299) / 300
                guard runs > 1 else { return addListedSkins(lines[...], from: index, to: letter, current: current) }
                for r in 0..<runs {
                    let run = lines[lines.count * r / runs ..< lines.count * (r + 1) / runs]
                    let first = index.entry(line: Int(run.first!)).name, last = index.entry(line: Int(run.last!)).name
                    letter.addItem(submenu("\(Self.clipped(first)) – \(Self.clipped(last))", LazyMenu { [unowned self] in
                        addListedSkins(run, from: index, to: $0, current: current)
                    }))
                }
            }))
        }
        let count = index.count - (nsfw ? 0 : index.nsfwCount)
        return submenu("All \(count.formatted()) Skins", menu)
    }

    private func addListedSkins(_ lines: ArraySlice<Int32>, from index: MuseumIndex, to menu: NSMenu, current: String?) {
        for line in lines {
            let e = index.entry(line: Int(line))
            let i = item(e.name, #selector(menuApplyListedSkin(_:)), state: e.md5 == current)
            i.tag = Int(line)
            menu.addItem(i)
        }
    }

    private static func clipped(_ name: String) -> String { name.count > 24 ? name.prefix(23) + "…" : name }

    private func skinItem(_ url: URL, md5: String?) -> NSMenuItem {
        let i = item(SkinCatalog.displayName(url.lastPathComponent), #selector(menuApplyLibrarySkin(_:)), state: settings.skinPath == url.path)
        i.representedObject = url
        i.image = md5.flatMap { catalog.thumbnail(md5: $0) }
        return i
    }

    func makeSizeMenu() -> NSMenu {
        let menu = NSMenu()
        for z in Settings.zoomLevels {
            let i = item(Self.zoomLabel(z), #selector(menuZoom(_:)), state: settings.zoom == z)
            i.representedObject = z
            menu.addItem(i)
        }
        menu.addItem(.separator())
        menu.addItem(item("Bigger", #selector(menuZoomIn), key: "="))
        menu.addItem(item("Smaller", #selector(menuZoomOut), key: "-"))
        return menu
    }

    func makeVisualizerMenu() -> NSMenu {
        let menu = NSMenu()
        for (title, mode) in [("Spectrum Analyzer", Settings.VisMode.spectrum), ("Oscilloscope", .oscilloscope), ("Off", .off)] {
            let i = item(title, #selector(menuVisMode(_:)), state: settings.visMode == mode)
            i.tag = mode.rawValue
            menu.addItem(i)
        }
        return menu
    }

    private func buildMainMenu() -> NSMenu {
        let bar = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(item("About Musicamp", #selector(menuAbout)))
        appMenu.addItem(.separator())
        appMenu.addItem(item("Hide Musicamp", #selector(NSApplication.hide(_:)), key: "h", target: NSApp))
        appMenu.addItem(item("Quit Musicamp", #selector(NSApplication.terminate(_:)), key: "q", target: NSApp))
        bar.addItem(submenu("Musicamp", appMenu))

        let controls = NSMenu(title: "Controls")
        controls.addItem(item("Play/Pause", #selector(menuPlayPause)))
        controls.addItem(item("Stop", #selector(menuStop), key: "."))
        controls.addItem(item("Next", #selector(menuNext), key: String(UnicodeScalar(NSRightArrowFunctionKey)!)))
        controls.addItem(item("Previous", #selector(menuPrevious), key: String(UnicodeScalar(NSLeftArrowFunctionKey)!)))
        bar.addItem(submenu("Controls", controls))

        let edit = NSMenu(title: "Edit")
        for (title, action, key) in [("Undo", Selector(("undo:")), "z"), ("Redo", Selector(("redo:")), "Z"), ("", nil, ""),
                                     ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
                                     ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")] as [(String, Selector?, String)] {
            edit.addItem(action.map { NSMenuItem(title: title, action: $0, keyEquivalent: key) } ?? .separator())
        }
        bar.addItem(submenu("Edit", edit))

        // Filled now so its shortcuts work before it's first opened, and again on each open.
        let skins = NSMenu(title: "Skins")
        fillSkinsMenu(skins)
        skins.delegate = self
        bar.addItem(submenu("Skins", skins))

        let view = NSMenu(title: "View")
        view.addItem(item("Equalizer", #selector(menuToggleEqualizer), key: "g"))
        view.addItem(item("Playlist", #selector(menuTogglePlaylist), key: "e"))
        view.addItem(item("Window Shade", #selector(menuToggleShade), key: "w"))
        view.addItem(.separator())
        view.addItem(submenu("Size", makeSizeMenu()))
        view.addItem(.separator())
        view.addItem(item("Pin in Place", #selector(menuTogglePinned), key: "p"))
        view.addItem(item("Always on Top", #selector(menuToggleAlwaysOnTop), key: "t"))
        bar.addItem(submenu("View", view))
        return bar
    }

    private func item(_ title: String, _ action: Selector, key: String = "", state: Bool = false, target: AnyObject? = nil) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = target ?? self
        i.state = state ? .on : .off
        return i
    }

    private func submenu(_ title: String, _ menu: NSMenu) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        menu.title = title
        i.submenu = menu
        return i
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(menuToggleEqualizer): menuItem.state = settings.equalizerVisible ? .on : .off
        case #selector(menuTogglePlaylist): menuItem.state = settings.playlistVisible ? .on : .off
        case #selector(menuToggleShade): menuItem.state = settings.shade ? .on : .off
        case #selector(menuTogglePinned): menuItem.state = settings.pinned ? .on : .off
        case #selector(menuToggleAlwaysOnTop): menuItem.state = settings.alwaysOnTop || settings.pinned ? .on : .off
        case #selector(menuZoom(_:)): menuItem.state = menuItem.representedObject as? CGFloat == settings.zoom ? .on : .off
        case #selector(menuZoomIn): return settings.zoom < Settings.zoomLevels.last!
        case #selector(menuZoomOut): return settings.zoom > Settings.zoomLevels[0]
        default: break
        }
        return true
    }

    @objc private func menuToggleEqualizer() { toggleEqualizer() }
    @objc private func menuTogglePlaylist() { togglePlaylist() }
    @objc private func menuToggleShade() { toggleShade() }
    @objc private func menuToggleAlwaysOnTop() { toggleAlwaysOnTop() }
    @objc private func menuTogglePinned() { togglePinned() }
    @objc private func menuZoom(_ sender: NSMenuItem) { if let z = sender.representedObject as? CGFloat { setZoom(z) } }
    @objc private func menuZoomIn() { stepZoom(1) }
    @objc private func menuZoomOut() { stepZoom(-1) }
    @objc private func menuShowMusic() { music.revealMusic() }
    @objc private func menuAbout() { showAbout() }
    @objc private func menuBrowse() { showSkinBrowser() }
    @objc private func menuPlayPause() { music.playPause() }
    @objc private func menuStop() { music.stop() }
    @objc private func menuNext() { music.next() }
    @objc private func menuPrevious() { music.previous() }
    @objc private func menuPlayPlaylist(_ sender: NSMenuItem) { music.playPlaylist(id: sender.tag) }
    @objc private func menuShowSkinsFolder() { NSWorkspace.shared.open(Self.skinsFolder) }
    @objc private func menuApplyLibrarySkin(_ sender: NSMenuItem) { applySkin(at: sender.representedObject as? URL) }
    @objc private func menuApplyMuseumSkin(_ sender: NSMenuItem) {
        guard let s = sender.representedObject as? MuseumSkin else { return }
        loadMuseumSkin(s)
    }
    @objc private func menuApplyListedSkin(_ sender: NSMenuItem) {
        guard let s = MuseumIndex.bundled?.entry(line: sender.tag).skin else { return }
        loadMuseumSkin(s)
    }
    @objc private func menuNextSkin() { cycleSkin(1) }
    @objc private func menuPreviousSkin() { cycleSkin(-1) }
    @objc private func menuRandomSkin() { randomSkin() }
    @objc private func menuKeepSkin() { keepCurrentSkin() }
    @objc private func menuVisMode(_ sender: NSMenuItem) {
        settings.visMode = Settings.VisMode(rawValue: sender.tag) ?? .spectrum
        updateEngine()
        mainWindow?.redraw()
    }

    private func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    // MARK: Snapshot rendering (verification)

    /// `Musicamp --render skin.wsz outdir`: renders the three windows at 1x with a fixed demo state, plus a 275x348 stack
    /// laid out like the Winamp Skin Museum's screenshots, and each window rolled up in window-shade mode.
    private func renderSnapshots(skinPath: String, outDir: String) {
        if let s = try? Skin.load(url: URL(fileURLWithPath: skinPath), fallback: baseSkin) { skin = s }
        settings.zoom = 1
        settings.shade = false
        settings.playlistSize = CGSize(width: 275, height: 116)
        music.injectDemoState()
        analyzer.injectDemoBars()
        eq = EQSettings(enabled: true, auto: false, preamp: 2, bands: [6, 4, 1, -2, -3, -1, 2, 4, 5, 6])
        let main = MainWindow(app: self), eqw = EqualizerWindow(app: self), pl = PlaylistWindow(app: self)
        mainWindow = main
        equalizerWindow = eqw
        playlistWindow = pl
        let out = URL(fileURLWithPath: outDir, isDirectory: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let shots = [("main", main.snapshot()), ("eq", eqw.snapshot()), ("playlist", pl.snapshot())]
        for (name, img) in shots { if let img { writePNG(img, out.appendingPathComponent("\(name).png")) } }
        if let ctx = CGContext(data: nil, width: 275, height: 348, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            for (i, (_, img)) in shots.enumerated() {
                if let img { ctx.draw(img, in: CGRect(x: 0, y: 348 - 116 * (i + 1), width: 275, height: 116)) }
            }
            if let stack = ctx.makeImage() { writePNG(stack, out.appendingPathComponent("stack.png")) }
        }
        (settings.shade, settings.eqShade, settings.playlistShade) = (true, true, true)
        for (name, w) in [("main", main), ("eq", eqw), ("playlist", pl)] as [(String, WinampWindow)] {
            if let img = w.snapshot() { writePNG(img, out.appendingPathComponent("\(name)-shade.png")) }
        }
        UserDefaults.standard.removePersistentDomain(forName: Self.renderSuite)
        print("rendered \(skin.name) -> \(out.path)")
    }

    private func writePNG(_ img: CGImage, _ url: URL) {
        let rep = NSBitmapImageRep(cgImage: img)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}

extension AppModel: NSMenuDelegate {
    /// The menu-bar Skins menu is rebuilt on open so new downloads and thumbnails show up.
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu.title == "Skins" else { return }
        menu.removeAllItems()
        fillSkinsMenu(menu)
    }
}
