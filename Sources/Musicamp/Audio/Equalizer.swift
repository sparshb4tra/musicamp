import Foundation

/// The equalizer's settings: what the EQ window shows and what `EqualizerDSP` applies.
struct EQSettings: Equatable, Codable {
    var enabled = false
    /// Load the song's own Music EQ preset (Get Info > Options > Equalizer) when it starts playing.
    var auto = false
    /// dB, -12...12.
    var preamp: Double = 0
    /// dB, -12...12, at `EqualizerDSP.frequencies`.
    var bands: [Double] = Array(repeating: 0, count: EqualizerDSP.bandCount)

    /// The preset these values came from, if they still match it.
    var presetName: String? { EQPreset.all.first { $0.preamp == preamp && $0.bands == bands }?.name }

    mutating func apply(_ p: EQPreset) {
        preamp = p.preamp
        bands = p.bands
    }

    func params(balance: Int) -> EqualizerDSP.Params {
        var p = EqualizerDSP.Params()
        p.enabled = enabled
        p.preamp = Float(preamp)
        for (i, b) in bands.prefix(EqualizerDSP.bandCount).enumerated() { p.bands[i] = Float(b) }
        p.balance = Float(max(-100, min(100, balance))) / 100
        return p
    }
}

struct EQPreset: Codable, Equatable {
    let name: String
    let preamp: Double
    let bands: [Double]

    /// Musicamp's own curves for the 60 Hz...16 kHz Winamp bands, named after the Music app's presets so songs
    /// that have a Music EQ preset assigned load the matching curve when AUTO is on.
    static let builtIn: [EQPreset] = [
        .init("Flat", 0, [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        .init("Acoustic", -2, [4.5, 4, 3, 1, 1.5, 1.5, 3, 3.5, 3, 2]),
        .init("Classical", -1.5, [4, 3, 2.5, 2, -1, -1, 0, 2, 3, 3.5]),
        .init("Dance", -3, [3.5, 6, 4.5, 0, 2, 3.5, 5, 4, 3.5, 0]),
        .init("Deep", -2, [4.5, 3.5, 1.5, 1, 3, 2.5, 1.5, -2, -3.5, -4.5]),
        .init("Electronic", -2, [4, 3.5, 1, 0, -2, 2, 1, 1.5, 4, 4.5]),
        .init("Hip-Hop", -2.5, [5, 4, 1.5, 3, -1, -1, 1.5, -0.5, 2, 3]),
        .init("Increase Bass", -3, [5.5, 4.5, 3.5, 2.5, 1, 0, 0, 0, 0, 0]),
        .init("Increase Treble", -3, [0, 0, 0, 0, 0, 1, 2.5, 3.5, 4.5, 5.5]),
        .init("Increase Vocals", -2, [-1.5, -3, -3, 1.5, 3.5, 3.5, 3, 1.5, 0, -1.5]),
        .init("Jazz", -1.5, [4, 3, 1.5, 2, -1.5, -1.5, 0, 1.5, 3, 3.5]),
        .init("Latin", -2, [4.5, 3, 0, 0, -1.5, -1.5, -1.5, 0, 3, 4.5]),
        .init("Loudness", -3, [6, 4, 0, -0.5, -1.5, 0, 0.5, 3, 5, 3]),
        .init("Lounge", -1.5, [-3, -1.5, -0.5, 1.5, 4, 2.5, 0, -1.5, 2, 1]),
        .init("Piano", -2, [3, 2, 0, 2.5, 3, 1.5, 3.5, 4.5, 3, 3.5]),
        .init("Pop", -2, [-1.5, -1, 0, 2, 4, 4, 2, 0, -1, -1.5]),
        .init("R&B", -3.5, [2.5, 7, 5.5, 1.5, -2.5, -1.5, 2.5, 3, 3, 3.5]),
        .init("Reduce Bass", 0, [-5.5, -4.5, -3.5, -2.5, -1, 0, 0, 0, 0, 0]),
        .init("Reduce Treble", 0, [0, 0, 0, 0, 0, -1, -2.5, -3.5, -4.5, -5.5]),
        .init("Rock", -2.5, [5, 4, 3, 1.5, -0.5, -1, 0.5, 2.5, 3.5, 4.5]),
        .init("Small Speakers", -2.5, [5.5, 4, 3.5, 2.5, 1, 0, -1, -2.5, -3.5, -4]),
        .init("Spoken Word", -2, [-3.5, -0.5, 0, 0.5, 3.5, 4.5, 4.5, 4, 2.5, 0]),
    ]

    private init(_ name: String, _ preamp: Double, _ bands: [Double]) {
        self.name = name
        self.preamp = preamp
        self.bands = bands
    }

    init(name: String, settings: EQSettings) {
        self.name = name
        preamp = settings.preamp
        bands = settings.bands
    }

    /// Presets saved from the PRESETS menu.
    static var user: [EQPreset] {
        get {
            guard let data = UserDefaults.standard.data(forKey: "eqUserPresets") else { return [] }
            return (try? JSONDecoder().decode([EQPreset].self, from: data)) ?? []
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "eqUserPresets") }
    }

    static var all: [EQPreset] { user + builtIn }

    static func named(_ name: String) -> EQPreset? {
        all.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// Whether the Music app's own EQ is on, and its preset if it names one, from Music's preferences (Music no longer
    /// exposes its EQ to scripts on macOS 26).
    static var musicOwnEQ: (on: Bool, preset: String?) {
        let domain = "com.apple.Music" as CFString
        return (CFPreferencesCopyAppValue("eqEnabled" as CFString, domain) as? Bool == true,
                CFPreferencesCopyAppValue("eqName" as CFString, domain) as? String)
    }
}
