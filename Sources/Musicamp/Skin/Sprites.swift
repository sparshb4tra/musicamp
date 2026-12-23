import CoreGraphics

/// Bitmaps a classic (Winamp 2.x) skin provides.
enum Sheet: String, CaseIterable {
    case main, cbuttons, titlebar, shufrep, posbar, volume, balance, monoster, playpaus
    case numbers, numsEx = "nums_ex", text, eqmain, eqEx = "eq_ex", pledit
}

struct Sprite: Hashable {
    let sheet: Sheet
    let rect: CGRect
    init(_ sheet: Sheet, _ x: Int, _ y: Int, _ w: Int, _ h: Int) {
        self.sheet = sheet
        rect = CGRect(x: x, y: y, width: w, height: h)
    }
    var size: CGSize { rect.size }
}

/// Sprite rectangles of the classic skin format (the same layout Winamp 2.9 and Webamp use).
enum S {
    // main.bmp
    static let mainBackground = Sprite(.main, 0, 0, 275, 116)

    // titlebar.bmp
    static let titleBar = Sprite(.titlebar, 27, 15, 275, 14)
    static let titleBarActive = Sprite(.titlebar, 27, 0, 275, 14)
    static let shadeBackground = Sprite(.titlebar, 27, 42, 275, 14)
    static let shadeBackgroundActive = Sprite(.titlebar, 27, 29, 275, 14)
    static let optionsPressed = Sprite(.titlebar, 0, 9, 9, 9)
    static let minimizePressed = Sprite(.titlebar, 9, 9, 9, 9)
    static let shadePressed = Sprite(.titlebar, 9, 18, 9, 9)
    static let unshadePressed = Sprite(.titlebar, 9, 27, 9, 9)
    static let closePressed = Sprite(.titlebar, 18, 9, 9, 9)
    static let clutterBar = Sprite(.titlebar, 304, 0, 8, 43)
    static let clutterO = Sprite(.titlebar, 304, 47, 8, 8)
    static let clutterA = Sprite(.titlebar, 312, 55, 8, 7)
    static let clutterI = Sprite(.titlebar, 320, 62, 8, 7)
    static let clutterD = Sprite(.titlebar, 328, 69, 8, 8)
    static let clutterV = Sprite(.titlebar, 336, 77, 8, 7)
    static let shadePositionBackground = Sprite(.titlebar, 0, 36, 17, 7)
    static let shadePositionThumb = Sprite(.titlebar, 20, 36, 3, 7)

    // cbuttons.bmp: [normal, pressed]
    static let previous = (Sprite(.cbuttons, 0, 0, 23, 18), Sprite(.cbuttons, 0, 18, 23, 18))
    static let play = (Sprite(.cbuttons, 23, 0, 23, 18), Sprite(.cbuttons, 23, 18, 23, 18))
    static let pause = (Sprite(.cbuttons, 46, 0, 23, 18), Sprite(.cbuttons, 46, 18, 23, 18))
    static let stop = (Sprite(.cbuttons, 69, 0, 23, 18), Sprite(.cbuttons, 69, 18, 23, 18))
    static let next = (Sprite(.cbuttons, 92, 0, 22, 18), Sprite(.cbuttons, 92, 18, 22, 18))
    static let eject = (Sprite(.cbuttons, 114, 0, 22, 16), Sprite(.cbuttons, 114, 16, 22, 16))

    // shufrep.bmp: [normal, pressed, selected, selected+pressed]
    static let shuffle = [Sprite(.shufrep, 28, 0, 47, 15), Sprite(.shufrep, 28, 15, 47, 15),
                          Sprite(.shufrep, 28, 30, 47, 15), Sprite(.shufrep, 28, 45, 47, 15)]
    static let repeatButton = [Sprite(.shufrep, 0, 0, 28, 15), Sprite(.shufrep, 0, 15, 28, 15),
                               Sprite(.shufrep, 0, 30, 28, 15), Sprite(.shufrep, 0, 45, 28, 15)]
    static let eqButton = [Sprite(.shufrep, 0, 61, 23, 12), Sprite(.shufrep, 46, 61, 23, 12),
                           Sprite(.shufrep, 0, 73, 23, 12), Sprite(.shufrep, 46, 73, 23, 12)]
    static let plButton = [Sprite(.shufrep, 23, 61, 23, 12), Sprite(.shufrep, 69, 61, 23, 12),
                           Sprite(.shufrep, 23, 73, 23, 12), Sprite(.shufrep, 69, 73, 23, 12)]

    // posbar.bmp
    static let positionBackground = Sprite(.posbar, 0, 0, 248, 10)
    static let positionThumb = Sprite(.posbar, 248, 0, 29, 10)
    static let positionThumbPressed = Sprite(.posbar, 278, 0, 29, 10)

    // volume.bmp / balance.bmp: 28 frames of 13px every 15px, thumbs below
    static let sliderThumb = Sprite(.volume, 15, 422, 14, 11)
    static let sliderThumbPressed = Sprite(.volume, 0, 422, 14, 11)

    // monoster.bmp
    static let stereo = Sprite(.monoster, 0, 12, 29, 12)
    static let stereoActive = Sprite(.monoster, 0, 0, 29, 12)
    static let mono = Sprite(.monoster, 29, 12, 27, 12)
    static let monoActive = Sprite(.monoster, 29, 0, 27, 12)

    // playpaus.bmp
    static let playing = Sprite(.playpaus, 0, 0, 9, 9)
    static let paused = Sprite(.playpaus, 9, 0, 9, 9)
    static let stopped = Sprite(.playpaus, 18, 0, 9, 9)
    static let notWorking = Sprite(.playpaus, 36, 0, 3, 9)
    static let working = Sprite(.playpaus, 39, 0, 3, 9)

    // eqmain.bmp
    static let eqBackground = Sprite(.eqmain, 0, 0, 275, 116)
    static let eqTitle = Sprite(.eqmain, 0, 149, 275, 14)
    static let eqTitleActive = Sprite(.eqmain, 0, 134, 275, 14)
    static let eqThumb = Sprite(.eqmain, 0, 164, 11, 11)
    static let eqThumbPressed = Sprite(.eqmain, 0, 176, 11, 11)
    static let eqClosePressed = Sprite(.eqmain, 0, 125, 9, 9)
    static let eqOn = [Sprite(.eqmain, 10, 119, 26, 12), Sprite(.eqmain, 128, 119, 26, 12),
                       Sprite(.eqmain, 69, 119, 26, 12), Sprite(.eqmain, 187, 119, 26, 12)]
    static let eqAuto = [Sprite(.eqmain, 36, 119, 32, 12), Sprite(.eqmain, 154, 119, 32, 12),
                         Sprite(.eqmain, 95, 119, 32, 12), Sprite(.eqmain, 213, 119, 32, 12)]
    static let eqPresets = Sprite(.eqmain, 224, 164, 44, 12)
    static let eqPresetsPressed = Sprite(.eqmain, 224, 176, 44, 12)
    static let eqGraphBackground = Sprite(.eqmain, 0, 294, 113, 19)
    static let eqGraphLineColors = Sprite(.eqmain, 115, 294, 1, 19)
    static let eqPreampLine = Sprite(.eqmain, 0, 314, 113, 1)
    /// One of 28 slider-groove frames (14 per row, 15px apart, rows 65px apart).
    // eq_ex.bmp: the equalizer's window-shade mode
    static let eqShadeBackground = (Sprite(.eqEx, 0, 15, 275, 14), Sprite(.eqEx, 0, 0, 275, 14))
    static let eqShadeVolumeThumbs = [Sprite(.eqEx, 1, 30, 3, 7), Sprite(.eqEx, 4, 30, 3, 7), Sprite(.eqEx, 7, 30, 3, 7)]
    static let eqShadeBalanceThumbs = [Sprite(.eqEx, 11, 30, 3, 7), Sprite(.eqEx, 14, 30, 3, 7), Sprite(.eqEx, 17, 30, 3, 7)]
    static let eqShadeButtonPressed = Sprite(.eqEx, 1, 38, 9, 9)
    static let eqUnshadeButtonPressed = Sprite(.eqEx, 1, 47, 9, 9)
    static let eqShadeClose = Sprite(.eqEx, 11, 38, 9, 9)
    static let eqShadeClosePressed = Sprite(.eqEx, 11, 47, 9, 9)

    static func eqSliderFrame(_ index: Int) -> Sprite {
        let i = max(0, min(27, index))
        return Sprite(.eqmain, 13 + (i % 14) * 15, 164 + (i / 14) * 65, 14, 63)
    }

    // pledit.bmp: [unfocused, focused]
    static let plTopLeft = (Sprite(.pledit, 0, 21, 25, 20), Sprite(.pledit, 0, 0, 25, 20))
    static let plTitle = (Sprite(.pledit, 26, 21, 100, 20), Sprite(.pledit, 26, 0, 100, 20))
    static let plTopTile = (Sprite(.pledit, 127, 21, 25, 20), Sprite(.pledit, 127, 0, 25, 20))
    static let plTopRight = (Sprite(.pledit, 153, 21, 25, 20), Sprite(.pledit, 153, 0, 25, 20))
    static let plLeftTile = Sprite(.pledit, 0, 42, 12, 29)
    static let plRightTile = Sprite(.pledit, 31, 42, 20, 29)
    static let plBottomTile = Sprite(.pledit, 179, 0, 25, 38)
    static let plBottomLeft = Sprite(.pledit, 0, 72, 125, 38)
    static let plBottomRight = Sprite(.pledit, 126, 72, 150, 38)
    static let plVisualizer = Sprite(.pledit, 205, 0, 75, 38)
    static let plScrollHandle = Sprite(.pledit, 52, 53, 8, 18)
    static let plScrollHandlePressed = Sprite(.pledit, 61, 53, 8, 18)
    static let plClosePressed = Sprite(.pledit, 52, 42, 9, 9)
    static let plShadeButtonPressed = Sprite(.pledit, 62, 42, 9, 9)
    static let plUnshadeButtonPressed = Sprite(.pledit, 150, 42, 9, 9)
    // Window-shade mode
    static let plShadeLeft = Sprite(.pledit, 72, 42, 25, 14)
    static let plShadeTile = Sprite(.pledit, 72, 57, 25, 14)
    static let plShadeRight = (Sprite(.pledit, 99, 57, 50, 14), Sprite(.pledit, 99, 42, 50, 14))
}

/// Glyph positions in text.bmp (5x6 cells).
enum Glyphs {
    static let cell = CGSize(width: 5, height: 6)
    private static let table: [Character: (Int, Int)] = {
        var t: [Character: (Int, Int)] = [:]
        for (i, c) in "abcdefghijklmnopqrstuvwxyz\"@".enumerated() { t[c] = (i, 0) }
        t[" "] = (30, 0)
        for (i, c) in "0123456789\u{2026}.:()-'!_+\\/[]^&%,=$#".enumerated() { t[c] = (i, 1) }
        for (i, c) in "\u{00E5}\u{00F6}\u{00E4}?*".enumerated() { t[c] = (i, 2) }
        let aliases: [Character: Character] = [
            "<": "[", ">": "]", "{": "(", "}": ")", "|": "/", ";": ":", "~": "-", "`": "'",
            "\u{2019}": "'", "\u{2018}": "'", "\u{201C}": "\"", "\u{201D}": "\"", "\u{2013}": "-",
            "\u{2014}": "-", "\u{00B7}": ".", "\u{2022}": "*",
        ]
        for (a, b) in aliases { t[a] = t[b] }
        return t
    }()

    /// Whether text.bmp can draw the character (directly or without its accent).
    static func supports(_ c: Character) -> Bool {
        let lower = Character(c.lowercased())
        if table[lower] != nil { return true }
        let folded = String(lower).folding(options: .diacriticInsensitive, locale: nil)
        return folded.count == 1 && folded.first.map { table[$0] != nil } == true
    }

    /// Top-left of the glyph in text.bmp; unknown characters fall back to accent-stripped, then space.
    static func origin(for c: Character) -> CGPoint {
        let lower = Character(c.lowercased())
        if let (col, row) = table[lower] { return CGPoint(x: col * 5, y: row * 6) }
        let folded = String(lower).folding(options: .diacriticInsensitive, locale: nil)
        if let f = folded.first, let (col, row) = table[f] { return CGPoint(x: col * 5, y: row * 6) }
        return CGPoint(x: 150, y: 0)
    }
}
