import AppKit

/// Preferences persisted in UserDefaults.
final class Settings {
    private let d: UserDefaults

    init(defaults: UserDefaults) { d = defaults }

    private func bool(_ key: String, _ fallback: Bool) -> Bool { d.object(forKey: key) == nil ? fallback : d.bool(forKey: key) }

    static let zoomLevels: [CGFloat] = [1, 1.5, 2, 2.5, 3]

    /// Window scale. The first launch picks 2x when the three stacked windows fit on the screen.
    var zoom: CGFloat {
        get {
            if d.object(forKey: "zoom") == nil {
                if d.bool(forKey: "doubleSize") { return 2 } // Earlier builds had only Double Size.
                let height = NSScreen.main?.visibleFrame.height ?? 800
                return (116 + 116 + 174) * 2 <= height ? 2 : 1
            }
            return CGFloat(d.double(forKey: "zoom"))
        }
        set { d.set(Double(newValue), forKey: "zoom") }
    }

    var alwaysOnTop: Bool { get { bool("alwaysOnTop", false) } set { d.set(newValue, forKey: "alwaysOnTop") } }
    /// Locked in place, above other windows, on every desktop.
    var pinned: Bool { get { bool("pinned", false) } set { d.set(newValue, forKey: "pinned") } }
    var shade: Bool { get { bool("shade", false) } set { d.set(newValue, forKey: "shade") } }
    var eqShade: Bool { get { bool("eqShade", false) } set { d.set(newValue, forKey: "eqShade") } }
    var playlistShade: Bool { get { bool("playlistShade", false) } set { d.set(newValue, forKey: "playlistShade") } }
    var equalizerVisible: Bool { get { bool("equalizerVisible", true) } set { d.set(newValue, forKey: "equalizerVisible") } }
    var playlistVisible: Bool { get { bool("playlistVisible", true) } set { d.set(newValue, forKey: "playlistVisible") } }
    var timeRemaining: Bool { get { bool("timeRemaining", false) } set { d.set(newValue, forKey: "timeRemaining") } }

    enum VisMode: Int { case spectrum, oscilloscope, off }
    var visMode: VisMode {
        get { VisMode(rawValue: d.integer(forKey: "visMode")) ?? .spectrum }
        set { d.set(newValue.rawValue, forKey: "visMode") }
    }

    var skinPath: String? { get { d.string(forKey: "skinPath") } set { d.set(newValue, forKey: "skinPath") } }
    /// Skin Museum skins applied lately, newest first.
    var recentSkins: [String] { get { d.stringArray(forKey: "recentSkins") ?? [] } set { d.set(newValue, forKey: "recentSkins") } }
    /// Include the museum's NSFW-flagged skins in Random Skin and the browser.
    var showNSFWSkins: Bool { get { bool("showNSFWSkins", false) } set { d.set(newValue, forKey: "showNSFWSkins") } }

    var equalizer: EQSettings {
        get { d.data(forKey: "equalizer").flatMap { try? JSONDecoder().decode(EQSettings.self, from: $0) } ?? EQSettings() }
        set { d.set(try? JSONEncoder().encode(newValue), forKey: "equalizer") }
    }

    /// -100 (left) ... 100 (right); applied to Music's audio only.
    var balance: Int { get { d.integer(forKey: "balance") } set { d.set(newValue, forKey: "balance") } }

    var playlistSize: CGSize {
        get {
            let w = d.double(forKey: "playlistWidth"), h = d.double(forKey: "playlistHeight")
            return CGSize(width: max(275, w), height: max(116, h == 0 ? 116 + 29 * 2 : h))
        }
        set {
            d.set(Double(newValue.width), forKey: "playlistWidth")
            d.set(Double(newValue.height), forKey: "playlistHeight")
        }
    }

    /// Window positions are stored as top-left corners so they survive size changes.
    func saveFrame(of w: WinampWindow) {
        guard w.window.isVisible else { return }
        let f = w.window.frame
        d.set([Double(f.minX), Double(f.maxY)], forKey: "topLeft." + key(w))
    }

    func topLeft(of w: WinampWindow) -> NSPoint? {
        guard let v = d.array(forKey: "topLeft." + key(w)) as? [Double], v.count == 2 else { return nil }
        let p = NSPoint(x: v[0], y: v[1])
        return NSScreen.screens.contains { $0.frame.insetBy(dx: -20, dy: -20).contains(p) } ? p : nil
    }

    private func key(_ w: WinampWindow) -> String { String(describing: type(of: w)) }
}
