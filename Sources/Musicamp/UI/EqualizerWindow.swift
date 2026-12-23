import AppKit

/// The Winamp equalizer. It drives Musicamp's own EQ on Music's audio (preamp + 10 bands, -12...+12 dB, at the
/// 60 Hz...16 kHz printed on the skin), so every slider move is heard immediately.
final class EqualizerWindow: WinampWindow {
    override var baseSize: CGSize { CGSize(width: 275, height: app.settings.eqShade ? 14 : 116) }
    override var regionName: String? { app.settings.eqShade ? "equalizerws" : "equalizer" }

    private static let sliderX: [CGFloat] = [21, 78, 96, 114, 132, 150, 168, 186, 204, 222, 240]

    /// dB (-12...12) -> Winamp slider value (0...100).
    private static func percent(_ db: Double) -> Double { max(0, min(100, 50 + db / 12 * 50)) }

    private var values: [Double] { [app.eq.preamp] + app.eq.bands }

    override func render(_ c: Canvas) {
        if app.settings.eqShade { renderShade(c); return }
        c.draw(S.eqBackground, at: 0, 0)
        c.draw(isActive ? S.eqTitleActive : S.eqTitle, at: 0, 0)
        if pressed == "close" { c.draw(S.eqClosePressed, at: 264, 3) }
        // Skins without eq_ex.bmp have no pressed shade button; Winamp shows their title bar unchanged.
        if pressed == "shade", app.skin.ships(.eqEx) { c.draw(S.eqShadeButtonPressed, at: 254, 3) }

        c.draw(S.eqOn[(app.eq.enabled ? 2 : 0) + (pressed == "on" ? 1 : 0)], at: 14, 18)
        c.draw(S.eqAuto[(app.eq.auto ? 2 : 0) + (pressed == "auto" ? 1 : 0)], at: 40, 18)
        c.draw(pressed == "presets" ? S.eqPresetsPressed : S.eqPresets, at: 217, 18)

        let v = values
        drawGraph(c, values: v)
        for (i, x) in Self.sliderX.enumerated() {
            let p = Self.percent(v[i])
            c.draw(S.eqSliderFrame(Int((p / 100 * 27).rounded())), at: x, 38)
            let thumb = pressed == "band\(i)" ? S.eqThumbPressed : S.eqThumb
            c.draw(thumb, at: x + 1, 38 + ((1 - p / 100) * 51).rounded())
        }
    }

    /// Rolled up to the title bar: volume and balance sliders, as in Winamp 2.9 (eq_ex.bmp, or the base skin's).
    private func renderShade(_ c: Canvas) {
        c.draw(isActive ? S.eqShadeBackground.1 : S.eqShadeBackground.0, at: 0, 0)
        let volume = Double(app.mainWindow?.displayedVolume ?? app.music.state.volume) / 100
        c.draw(S.eqShadeVolumeThumbs[Self.third(volume)], at: 61 + (volume * 94).rounded(), 4)
        let balance = (Double(app.settings.balance) + 100) / 200
        c.draw(S.eqShadeBalanceThumbs[Self.third(balance)], at: 164 + (balance * 40).rounded(), 4)
        if pressed == "shade" { c.draw(S.eqUnshadeButtonPressed, at: 254, 3) }
        c.draw(pressed == "close" ? S.eqShadeClosePressed : S.eqShadeClose, at: 264, 3)
    }

    /// The shade sliders' thumbs come in three looks, for the left, middle and right of their range.
    private static func third(_ fraction: Double) -> Int { max(0, min(2, Int(fraction * 3))) }

    /// The little curve above the sliders: a spline through the 10 bands, coloured by eqmain's line-colour strip.
    private func drawGraph(_ c: Canvas, values v: [Double]) {
        let origin = CGPoint(x: 86, y: 17)
        c.draw(S.eqGraphBackground, at: origin.x, origin.y)
        let preampY = ((1 - Self.percent(v[0]) / 100) * 18).rounded()
        c.draw(S.eqPreampLine, at: origin.x, origin.y + preampY)

        let ys = v[1...].map { (1 - Self.percent($0) / 100) * 18 }
        let curve = Spline.interpolate(xs: (0..<10).map { Double($0 * 12) }, ys: Array(ys), count: 109)
        var last = Int(ys[0].rounded())
        for x in 0..<curve.count {
            let y = max(0, min(18, Int(curve[x].rounded())))
            let top = min(y, last), height = abs(last - y) + 1
            for row in top..<(top + height) {
                if let color = app.skin.pixel(.eqmain, 115, 294 + row) {
                    c.fill(CGRect(x: origin.x + 2 + CGFloat(x), y: origin.y + CGFloat(row), width: 1, height: 1), color)
                }
            }
            last = y
        }
    }

    override func controls() -> [Control] {
        let titleButtons = [
            Control(id: "shade", rect: CGRect(x: 254, y: 3, width: 9, height: 9), kind: .button { [unowned self] in app.toggleEqualizerShade() }),
            Control(id: "close", rect: CGRect(x: 264, y: 3, width: 9, height: 9), kind: .button { [unowned self] in app.toggleEqualizer() }),
        ]
        if app.settings.eqShade {
            return titleButtons + [
                Control(id: "volume", rect: CGRect(x: 61, y: 3, width: 97, height: 9), kind: .drag { [unowned self] p, ph in
                    app.mainWindow?.dragVolume(to: Int((max(0, min(1, (p.x - 61 - 1.5) / 94)) * 100).rounded()), ph)
                }),
                Control(id: "balance", rect: CGRect(x: 164, y: 3, width: 43, height: 9), kind: .drag { [unowned self] p, ph in
                    app.dragBalance(to: Int(((max(0, min(1, (p.x - 164 - 1.5) / 40)) * 200) - 100).rounded()), ph)
                }),
            ]
        }
        var list: [Control] = titleButtons + [
            Control(id: "on", rect: CGRect(x: 14, y: 18, width: 26, height: 12), kind: .button { [unowned self] in
                app.updateEQ { $0.enabled.toggle() }
                app.flash(app.eq.enabled ? "EQ on" : "EQ off", seconds: 1)
            }),
            Control(id: "auto", rect: CGRect(x: 40, y: 18, width: 32, height: 12), kind: .button { [unowned self] in
                app.updateEQ { $0.auto.toggle() }
                app.flash(app.eq.auto ? "Auto: songs load their own Music EQ preset" : "Auto off", seconds: 2.5)
                if app.eq.auto { app.applySongEQ() }
            }),
            Control(id: "presets", rect: CGRect(x: 217, y: 18, width: 44, height: 12), kind: .press { [unowned self] e, _ in showPresets(e) }),
        ]
        for (i, x) in Self.sliderX.enumerated() {
            list.append(Control(id: "band\(i)", rect: CGRect(x: x, y: 38, width: 14, height: 63), kind: .drag { [unowned self] p, ph in
                drag(index: i, y: p.y, phase: ph)
            }))
        }
        return list
    }

    private func drag(index: Int, y: CGFloat, phase: DragPhase) {
        let percent = Double(max(0, min(1, 1 - (y - 38 - 5.5) / 51))) * 100
        var db = (percent - 50) / 50 * 12
        if abs(db) < 0.6 { db = 0 }
        set(index: index, db: (db * 10).rounded() / 10)
        if phase == .ended { app.clearFlash(after: 1) }
    }

    /// Moving a slider turns the EQ on, as in Music's own equalizer.
    private func set(index: Int, db: Double) {
        let wasOff = !app.eq.enabled
        app.updateEQ { eq in
            eq.enabled = true
            if index == 0 { eq.preamp = db } else { eq.bands[index - 1] = db }
        }
        let label = index == 0 ? "Preamp" : Self.label(EqualizerDSP.frequencies[index - 1])
        app.flash(String(format: "%@EQ: %@ %@%.1f DB", wasOff ? "EQ on - " : "", label, db > 0 ? "+" : "", db))
    }

    override func doubleClicked(at p: CGPoint) {
        if p.y < 14 { app.toggleEqualizerShade() }
    }

    override func scrollWheel(_ event: NSEvent) {
        if app.settings.eqShade { app.mainWindow?.scrollWheel(event); return }
        let p = view.convert(event.locationInWindow, from: nil)
        let x = p.x / zoom, y = p.y / zoom
        guard y >= 38, y < 101, let i = Self.sliderX.firstIndex(where: { x >= $0 && x < $0 + 14 }) else { return }
        let step = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.05 : 0.5)
        guard abs(step) >= 0.05 else { return }
        let current = values[i]
        set(index: i, db: max(-12, min(12, ((current + step) * 10).rounded() / 10)))
        app.clearFlash(after: 1)
    }

    // MARK: Presets

    private func showPresets(_ event: NSEvent) {
        pressed = "presets"
        redraw()
        let menu = NSMenu()
        let current = app.eq.presetName
        func add(_ preset: EQPreset) {
            let item = NSMenuItem(title: preset.name, action: #selector(choosePreset(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = preset.name
            item.state = preset.name == current ? .on : .off
            menu.addItem(item)
        }
        let user = EQPreset.user
        if !user.isEmpty {
            user.forEach(add)
            menu.addItem(.separator())
        }
        EQPreset.builtIn.forEach(add)
        menu.addItem(.separator())
        let save = NSMenuItem(title: "Save Preset…", action: #selector(savePreset), keyEquivalent: "")
        save.target = self
        menu.addItem(save)
        if !user.isEmpty {
            let delete = NSMenu()
            for p in user {
                let item = NSMenuItem(title: p.name, action: #selector(deletePreset(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = p.name
                delete.addItem(item)
            }
            let i = NSMenuItem(title: "Delete Preset", action: nil, keyEquivalent: "")
            i.submenu = delete
            menu.addItem(i)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 217 * zoom, y: 30 * zoom), in: view)
        pressed = nil
        redraw()
    }

    @objc private func choosePreset(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String, let preset = EQPreset.named(name) else { return }
        app.updateEQ { eq in
            eq.apply(preset)
            eq.enabled = true
        }
        app.flash("EQ: \(preset.name)", seconds: 1.5)
    }

    @objc private func savePreset() {
        let alert = NSAlert()
        alert.messageText = "Save Equalizer Preset"
        alert.informativeText = "Saves the current sliders. A preset with the same name is replaced."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = "Preset name"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        EQPreset.user = EQPreset.user.filter { $0.name.caseInsensitiveCompare(name) != .orderedSame } + [EQPreset(name: name, settings: app.eq)]
        app.flash("Saved preset \(name)", seconds: 1.5)
    }

    @objc private func deletePreset(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        EQPreset.user = EQPreset.user.filter { $0.name != name }
        redraw()
    }

    private static func label(_ f: Double) -> String { f < 1000 ? "\(Int(f))HZ" : "\(Int(f / 1000))KHZ" }
}

/// Natural cubic spline, used to draw the EQ curve.
enum Spline {
    static func interpolate(xs: [Double], ys: [Double], count: Int) -> [Double] {
        let n = xs.count
        guard n > 1 else { return Array(repeating: ys.first ?? 0, count: count) }
        var a = ys, b = [Double](repeating: 0, count: n), d = [Double](repeating: 0, count: n)
        var h = [Double](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) { h[i] = xs[i + 1] - xs[i] }
        var alpha = [Double](repeating: 0, count: n)
        for i in 1..<(n - 1) { alpha[i] = 3 / h[i] * (a[i + 1] - a[i]) - 3 / h[i - 1] * (a[i] - a[i - 1]) }
        var c = [Double](repeating: 0, count: n), l = [Double](repeating: 1, count: n)
        var mu = [Double](repeating: 0, count: n), z = [Double](repeating: 0, count: n)
        for i in 1..<(n - 1) {
            l[i] = 2 * (xs[i + 1] - xs[i - 1]) - h[i - 1] * mu[i - 1]
            mu[i] = h[i] / l[i]
            z[i] = (alpha[i] - h[i - 1] * z[i - 1]) / l[i]
        }
        for j in stride(from: n - 2, through: 0, by: -1) {
            c[j] = z[j] - mu[j] * c[j + 1]
            b[j] = (a[j + 1] - a[j]) / h[j] - h[j] * (c[j + 1] + 2 * c[j]) / 3
            d[j] = (c[j + 1] - c[j]) / (3 * h[j])
        }
        a = ys
        return (0..<count).map { k in
            let x = Double(k)
            var i = 0
            while i < n - 2, x > xs[i + 1] { i += 1 }
            let dx = x - xs[i]
            return a[i] + b[i] * dx + c[i] * dx * dx + d[i] * dx * dx * dx
        }
    }
}
