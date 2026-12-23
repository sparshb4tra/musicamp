import AppKit

/// Winamp's playlist editor showing the Music app's current playlist. Double-click a song to play it.
final class PlaylistWindow: WinampWindow {
    override var baseSize: CGSize {
        let size = app.settings.playlistSize
        return app.settings.playlistShade ? CGSize(width: size.width, height: 14) : size
    }
    override var drawsSystemText: Bool { true }

    private var scrollRow = 0
    private var selection: Set<Int> = []
    private var anchor: Int?
    private var resizeStart: (mouse: NSPoint, size: CGSize)?
    private var lastTrackID = ""

    private var list: PlaylistSnapshot { app.music.playlist }
    private var font: NSFont {
        NSFont(name: app.skin.playlist.fontName, size: 9) ?? NSFont(name: "Arial", size: 9) ?? .systemFont(ofSize: 9)
    }
    /// Rows of the full-size window, so scrolling stays put while the window is shaded.
    private var rowsVisible: Int { max(1, Int((app.settings.playlistSize.height - 58 - 6) / 13)) }
    private var maxScroll: Int { max(0, list.count - rowsVisible) }

    // MARK: Drawing

    override func render(_ c: Canvas) {
        if app.settings.playlistShade { renderShade(c); return }
        let w = baseSize.width, h = baseSize.height
        let colors = app.skin.playlist
        c.fill(CGRect(x: 12, y: 20, width: w - 32, height: h - 58), colors.normalBackground)
        drawRows(c, width: w)

        let focused = isActive
        c.tile(focused ? S.plTopTile.1 : S.plTopTile.0, in: CGRect(x: 25, y: 0, width: w - 50, height: 20))
        c.draw(focused ? S.plTopLeft.1 : S.plTopLeft.0, at: 0, 0)
        c.draw(focused ? S.plTitle.1 : S.plTitle.0, at: floor((w - 100) / 2), 0)
        c.draw(focused ? S.plTopRight.1 : S.plTopRight.0, at: w - 25, 0)
        c.tile(S.plLeftTile, in: CGRect(x: 0, y: 20, width: 12, height: h - 58))
        c.tile(S.plRightTile, in: CGRect(x: w - 20, y: 20, width: 20, height: h - 58))
        c.tile(S.plBottomTile, in: CGRect(x: 125, y: h - 38, width: w - 275, height: 38))
        c.draw(S.plBottomLeft, at: 0, h - 38)
        c.draw(S.plBottomRight, at: w - 150, h - 38)
        if pressed == "close" { c.draw(S.plClosePressed, at: w - 11, 3) }
        if pressed == "shade" { c.draw(S.plShadeButtonPressed, at: w - 21, 3) }

        let track = h - 58 - 18
        let frac = maxScroll > 0 ? CGFloat(scrollRow) / CGFloat(maxScroll) : 0
        c.draw(pressed == "scroll" ? S.plScrollHandlePressed : S.plScrollHandle, at: w - 15, 20 + (frac * track).rounded())

        // Running time ("selected / whole playlist", as in Winamp) and the mini clock.
        let selected = selection.filter { $0 < list.count }.reduce(0.0) { $0 + list.durations[$1] }
        c.bitmapText("\(Self.longClock(selected))/\(Self.longClock(list.totalDuration))", at: CGPoint(x: w - 143, y: h - 28), width: 70)
        let s = app.music.state
        if s.track != nil, s.playState != .stopped, let main = app.mainWindow {
            let pos = main.displayedPosition()
            let shown = app.settings.timeRemaining ? max(0, (s.track?.duration ?? 0) - pos) : pos
            let text = String(format: "%@%d:%02d", app.settings.timeRemaining ? "-" : "", min(99, Int(shown) / 60), Int(shown) % 60)
            c.bitmapText(String(repeating: " ", count: max(0, 5 - text.count)) + text, at: CGPoint(x: w - 84, y: h - 15), width: 25)
        }
    }

    /// Rolled up to one bar showing the playing song and its length, as in Winamp.
    private func renderShade(_ c: Canvas) {
        let w = baseSize.width
        c.tile(S.plShadeTile, in: CGRect(x: 25, y: 0, width: w - 75, height: 14))
        c.draw(S.plShadeLeft, at: 0, 0)
        c.draw(isActive ? S.plShadeRight.1 : S.plShadeRight.0, at: w - 50, 0)
        if pressed == "shade" { c.draw(S.plUnshadeButtonPressed, at: w - 21, 3) }
        if pressed == "close" { c.draw(S.plClosePressed, at: w - 11, 3) }

        guard let t = app.music.state.track else { return }
        let time = MainWindow.clock(t.duration)
        let timeX = w - 30 - CGFloat(time.count * 5)
        c.bitmapText(time, at: CGPoint(x: timeX, y: 4), width: CGFloat(time.count * 5))
        let number = list.persistentIDs.firstIndex(of: t.persistentID).map { "\($0 + 1). " } ?? ""
        let title = number + (t.artist.isEmpty ? t.title : "\(t.artist) - \(t.title)")
        let titleWidth = timeX - 5 - 5
        if app.isGlyphable(title) {
            c.bitmapText(title, at: CGPoint(x: 5, y: 4), width: titleWidth)
        } else {
            app.drawSystemMarquee(c, text: title, in: CGRect(x: 5, y: 3, width: titleWidth, height: 8), scrolls: false)
        }
    }

    private func drawRows(_ c: Canvas, width w: CGFloat) {
        let colors = app.skin.playlist
        let currentID = app.music.state.track?.persistentID
        let f = font
        for row in 0..<rowsVisible {
            let i = scrollRow + row
            guard i < list.count else { break }
            let rect = CGRect(x: 12, y: 23 + CGFloat(row) * 13, width: w - 32, height: 13)
            if selection.contains(i) { c.fill(rect, colors.selectedBackground) }
            let color = list.persistentIDs[i] == currentID ? colors.current : colors.normal
            let duration = MainWindow.clock(list.durations[i])
            let durationWidth = Canvas.textWidth(duration, font: f) + 6
            let artist = list.artists[i]
            let title = "\(i + 1). \(artist.isEmpty ? "" : artist + " - ")\(list.titles[i])"
            c.systemText(title, in: CGRect(x: rect.minX + 3, y: rect.minY, width: rect.width - durationWidth - 3, height: 13), font: f, color: color)
            c.systemText(duration, in: CGRect(x: rect.maxX - durationWidth, y: rect.minY, width: durationWidth - 3, height: 13), font: f, color: color, alignment: .right)
        }
        if list.count == 0 {
            let hint = app.music.state.running ? "Play a playlist in Music to see it here." : "Music isn't running."
            c.systemText(hint, in: CGRect(x: 15, y: 23, width: w - 38, height: 13), font: f, color: colors.normal)
        }
    }

    static func longClock(_ seconds: Double) -> String {
        let s = Int(seconds)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    // MARK: Controls

    override func controls() -> [Control] {
        let w = baseSize.width, h = baseSize.height
        let titleButtons = [
            Control(id: "shade", rect: CGRect(x: w - 21, y: 3, width: 9, height: 9), kind: .button { [unowned self] in app.togglePlaylistShade() }),
            Control(id: "close", rect: CGRect(x: w - 11, y: 3, width: 9, height: 9), kind: .button { [unowned self] in app.togglePlaylist() }),
        ]
        if app.settings.playlistShade { return titleButtons }
        var controls = titleButtons + [
            Control(id: "rows", rect: CGRect(x: 12, y: 20, width: w - 32, height: h - 58), kind: .press { [unowned self] e, p in clickRow(p, event: e) }),
            Control(id: "scroll", rect: CGRect(x: w - 15, y: 20, width: 8, height: h - 58), kind: .drag { [unowned self] p, _ in
                let track = h - 58 - 18
                let f = max(0, min(1, (p.y - 20 - 9) / track))
                scrollRow = Int((f * CGFloat(maxScroll)).rounded())
            }),
            Control(id: "resize", rect: CGRect(x: w - 20, y: h - 20, width: 20, height: 20), kind: .drag { [unowned self] _, ph in resize(ph) }),
            Control(id: "add", rect: CGRect(x: 14, y: h - 30, width: 22, height: 18), kind: .press { [unowned self] e, _ in showAddMenu(e) }),
            Control(id: "rem", rect: CGRect(x: 43, y: h - 30, width: 22, height: 18), kind: .press { [unowned self] e, _ in showRemoveMenu(e) }),
            Control(id: "sel", rect: CGRect(x: 72, y: h - 30, width: 22, height: 18), kind: .press { [unowned self] e, _ in showSelectMenu(e) }),
            Control(id: "misc", rect: CGRect(x: 101, y: h - 30, width: 22, height: 18), kind: .press { [unowned self] e, _ in showMiscMenu(e) }),
            Control(id: "list", rect: CGRect(x: w - 44, y: h - 30, width: 22, height: 18), kind: .press { [unowned self] _, _ in app.showPlaylistPicker(in: view) }),
        ]
        let transport: [(String, () -> Void)] = [
            ("prev", { [unowned self] in app.music.previous() }), ("play", { [unowned self] in app.play() }),
            ("pause", { [unowned self] in app.music.playPause() }), ("stop", { [unowned self] in app.music.stop() }),
            ("next", { [unowned self] in app.music.next() }),
        ]
        for (i, (id, action)) in transport.enumerated() {
            controls.append(Control(id: "mini-\(id)", rect: CGRect(x: w - 147 + CGFloat(i) * 10, y: h - 16, width: 10, height: 10), kind: .button(action)))
        }
        controls.append(Control(id: "mini-eject", rect: CGRect(x: w - 97, y: h - 16, width: 10, height: 10), kind: .press { [unowned self] _, _ in app.showPlaylistPicker(in: view) }))
        return controls
    }

    private func clickRow(_ p: CGPoint, event: NSEvent) {
        let i = scrollRow + Int((p.y - 23) / 13)
        guard p.y >= 23, i >= 0, i < list.count else {
            selection = []
            return
        }
        if event.modifierFlags.contains(.command) {
            if selection.contains(i) { selection.remove(i) } else { selection.insert(i) }
            anchor = i
        } else if event.modifierFlags.contains(.shift), let a = anchor {
            selection = Set(min(a, i)...max(a, i))
        } else {
            selection = [i]
            anchor = i
        }
        if event.clickCount >= 2 { play(i) }
    }

    private func play(_ i: Int) {
        // A song played from the Apple Music catalog is shown on its own (id 0) and is already playing.
        guard list.id != 0 else { return }
        app.music.playTrack(index: i, playlistID: list.id)
    }

    override func doubleClicked(at p: CGPoint) {
        if p.y < 20 { app.togglePlaylistShade() } // The title bar (the whole window when shaded).
    }

    override func keyDown(_ e: NSEvent) -> Bool {
        guard !app.settings.playlistShade else { return false } // The list (and any selection) is hidden.
        let cmd = e.modifierFlags.contains(.command)
        switch (e.keyCode, cmd) {
        case (0, true): selectAll() // ⌘A
        case (51, _), (117, _): confirmRemove() // delete, forward delete
        case (36, _), (76, _): // return, enter
            if let i = selection.min() { play(i) }
        case (125, false), (126, false): // down, up
            let current = anchor ?? (e.keyCode == 125 ? -1 : list.count)
            let i = max(0, min(list.count - 1, current + (e.keyCode == 125 ? 1 : -1)))
            guard list.count > 0 else { return true }
            selection = [i]
            anchor = i
            if i < scrollRow { scrollRow = i } else if i >= scrollRow + rowsVisible { scrollRow = i - rowsVisible + 1 }
        default: return false
        }
        redraw()
        return true
    }

    // MARK: Menus (ADD / REM / SEL / MISC)

    private func popUp(_ menu: NSMenu, at x: CGFloat) {
        menu.popUp(positioning: nil, at: NSPoint(x: x * zoom, y: (baseSize.height - 30) * zoom), in: view)
    }

    private func menuItem(_ title: String, _ action: Selector, enabled: Bool = true, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: enabled ? action : nil, keyEquivalent: key)
        item.target = self
        return item
    }

    private func showAddMenu(_ event: NSEvent) {
        guard app.music.state.track != nil else {
            let menu = NSMenu()
            menu.addItem(menuItem("Add Current Song to Playlist", #selector(noop), enabled: false))
            popUp(menu, at: 14)
            return
        }
        app.music.fetchEditablePlaylists { [weak self] refs in
            guard let self else { return }
            let menu = NSMenu()
            let sub = NSMenu()
            for ref in refs {
                let item = self.menuItem(ref.name, #selector(self.addToPlaylist(_:)))
                item.tag = ref.id
                sub.addItem(item)
            }
            let add = NSMenuItem(title: "Add Current Song to Playlist", action: nil, keyEquivalent: "")
            add.submenu = sub
            add.isEnabled = !refs.isEmpty
            menu.addItem(add)
            self.popUp(menu, at: 14)
        }
    }

    private func showRemoveMenu(_ event: NSEvent) {
        let menu = NSMenu()
        let count = selection.count
        let title = count > 1 ? "Remove \(count) Songs from \"\(list.name)\"" : "Remove Selected Song from \"\(list.name)\""
        menu.addItem(menuItem(list.editable ? title : "Only your own playlists can be edited", #selector(confirmRemove), enabled: list.editable && count > 0))
        popUp(menu, at: 43)
    }

    private func showSelectMenu(_ event: NSEvent) {
        let menu = NSMenu()
        menu.addItem(menuItem("Select All", #selector(selectAll), key: "a"))
        menu.addItem(menuItem("Select None", #selector(selectNone)))
        menu.addItem(menuItem("Invert Selection", #selector(invertSelection)))
        popUp(menu, at: 72)
    }

    private func showMiscMenu(_ event: NSEvent) {
        let menu = NSMenu()
        let track = app.music.state.track
        let favorite = menuItem("Favorite Song", #selector(toggleFavorite), enabled: track != nil)
        favorite.state = track?.favorited == true ? .on : .off
        menu.addItem(favorite)
        menu.addItem(menuItem("Show Song in Music", #selector(revealSong), enabled: track != nil))
        menu.addItem(menuItem("Copy Song Name", #selector(copySong), enabled: track != nil))
        menu.addItem(.separator())
        menu.addItem(menuItem("Scroll to Playing Song", #selector(scrollToCurrent), enabled: track != nil))
        popUp(menu, at: 101)
    }

    @objc private func noop() {}

    @objc private func addToPlaylist(_ sender: NSMenuItem) {
        app.music.addCurrentTrack(toPlaylist: sender.tag)
        app.flash("Added to \(sender.title)", seconds: 1.5)
    }

    @objc private func confirmRemove() {
        let items = selection.sorted().filter { $0 < list.count }
        guard list.editable, !items.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = items.count == 1 ? "Remove \"\(list.titles[items[0]])\" from \"\(list.name)\"?" : "Remove \(items.count) songs from \"\(list.name)\"?"
        alert.informativeText = "They stay in your library."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        app.music.removeTracks(items.map { (index: $0, persistentID: list.persistentIDs[$0]) }, fromPlaylist: list.id)
        selection = []
        redraw()
    }

    @objc private func selectAll() { selection = Set(0..<list.count); redraw() }
    @objc private func selectNone() { selection = []; redraw() }
    @objc private func invertSelection() { selection = Set(0..<list.count).subtracting(selection); redraw() }

    @objc private func toggleFavorite() {
        guard let t = app.music.state.track else { return }
        app.music.setFavorite(!t.favorited)
        app.flash(t.favorited ? "Removed from favorites" : "Added to favorites", seconds: 1.5)
    }

    @objc private func revealSong() { app.music.revealCurrentTrack() }

    @objc private func copySong() {
        guard let t = app.music.state.track else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(t.artist.isEmpty ? t.title : "\(t.artist) - \(t.title)", forType: .string)
        app.flash("Copied", seconds: 1)
    }

    @objc private func scrollToCurrent() {
        lastTrackID = ""
        trackChanged(force: true)
        redraw()
    }

    // MARK: Resize & scroll

    private func resize(_ phase: DragPhase) {
        let mouse = NSEvent.mouseLocation
        switch phase {
        case .began:
            resizeStart = (mouse, baseSize)
        case .moved, .ended:
            guard let start = resizeStart else { return }
            let dx = (mouse.x - start.mouse.x) / zoom, dy = (start.mouse.y - mouse.y) / zoom
            let cols = max(0, ((start.size.width - 275 + dx) / 25).rounded())
            let rows = max(0, ((start.size.height - 116 + dy) / 29).rounded())
            let size = CGSize(width: 275 + cols * 25, height: 116 + rows * 29)
            if size != app.settings.playlistSize {
                app.settings.playlistSize = size
                scrollRow = min(scrollRow, maxScroll)
                applySize()
            }
            if phase == .ended { resizeStart = nil }
        }
    }

    override func scrollWheel(_ event: NSEvent) {
        let rows = event.hasPreciseScrollingDeltas ? -event.scrollingDeltaY / 13 : -event.scrollingDeltaY * 3
        scrollAccumulator += rows
        let whole = Int(scrollAccumulator)
        guard whole != 0 else { return }
        scrollAccumulator -= CGFloat(whole)
        scrollRow = max(0, min(maxScroll, scrollRow + whole))
        redraw()
    }
    private var scrollAccumulator: CGFloat = 0

    /// Keeps the playing song in view when the track changes.
    func trackChanged(force: Bool = false) {
        guard let id = app.music.state.track?.persistentID, force || id != lastTrackID else { return }
        guard let i = list.persistentIDs.firstIndex(of: id) else { return }
        lastTrackID = id
        if force || i < scrollRow || i >= scrollRow + rowsVisible {
            scrollRow = max(0, min(maxScroll, i - rowsVisible / 2))
        }
    }

    func playlistChanged() {
        selection = selection.filter { $0 < list.count }
        scrollRow = min(scrollRow, maxScroll)
        lastTrackID = ""
        trackChanged()
    }
}
