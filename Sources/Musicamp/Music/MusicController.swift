import AppKit
import os

let musicLog = Logger(subsystem: "me.sp4rsh.Musicamp", category: "music")

enum PlayState { case stopped, playing, paused }
enum RepeatMode { case off, one, all }

struct NowPlaying: Equatable {
    var persistentID = ""
    var title = ""
    var artist = ""
    var album = ""
    var genre = ""
    var year = 0
    var kind = ""
    var duration: Double = 0
    var bitRate = 0
    var sampleRate = 0
    /// The song's own EQ preset in Music (Get Info > Options), used by the equalizer's AUTO button.
    var trackEQ = ""
    var favorited = false
}

enum Permission { case unknown, granted, denied }

struct MusicState: Equatable {
    var running = false
    var permission = Permission.unknown
    var playState = PlayState.stopped
    var track: NowPlaying?
    var position: Double = 0
    var positionAt: TimeInterval = 0
    var volume = 50
    var shuffle = false
    var repeatMode = RepeatMode.off

    /// Position extrapolated from the last poll, so the clock and seek bar move smoothly between polls.
    func position(at now: TimeInterval) -> Double {
        var p = position
        if playState == .playing { p += now - positionAt }
        if let d = track?.duration, d > 0 { p = min(p, d) }
        return max(0, p)
    }
}

struct PlaylistSnapshot: Equatable {
    var id = 0
    var persistentID = ""
    var name = ""
    /// A plain playlist of the user's own, which ADD and REM may change.
    var editable = false
    var titles: [String] = []
    var artists: [String] = []
    var durations: [Double] = []
    var persistentIDs: [String] = []
    var count: Int { titles.count }
    var totalDuration: Double { durations.reduce(0, +) }
}

struct PlaylistRef: Hashable { let id: Int; let name: String }

/// Talks to the Music app: polls its state, listens for track changes, and sends commands. All Apple Events run on one serial queue.
final class MusicController {
    static let bundleID = "com.apple.Music"

    private let ae = AppleEventClient(bundleID: bundleID)
    private let queue = DispatchQueue(label: "musicamp.music", qos: .userInitiated)

    /// Main-thread copies.
    private(set) var state = MusicState()
    private(set) var playlist = PlaylistSnapshot()
    var onState: [(MusicState) -> Void] = []
    var onPlaylist: [(PlaylistSnapshot) -> Void] = []

    // Queue-only state.
    private var bg = MusicState()
    private var bgPlaylistPID = ""
    private var bgPlaylistPIDs: Set<String> = []
    private var lastTrackFetch: TimeInterval = 0
    /// Music's own now-playing broadcast. On macOS 26 scripting can't see songs that aren't in the library, so this fills in.
    private var broadcast: [AnyHashable: Any] = [:]
    private var timer: Timer?

    var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).isEmpty }

    func start() {
        DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name("com.apple.Music.playerInfo"), object: nil, queue: .main) { [weak self] note in
            let info = note.userInfo ?? [:]
            self?.queue.async { self?.broadcast = info }
            self?.refresh(track: true)
        }
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                if app?.bundleIdentifier == Self.bundleID { self?.refresh(track: true, playlist: true) }
            }
        }
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        refresh(track: true, playlist: true)
    }

    // MARK: Polling

    /// Coalesces refresh requests: while one is queued (e.g. the first-run permission prompt is up), later ones merge into it.
    func refresh(track: Bool = false, playlist: Bool = false) {
        pendingLock.lock()
        pending.track = pending.track || track
        pending.playlist = pending.playlist || playlist
        let alreadyQueued = pending.queued
        pending.queued = true
        pendingLock.unlock()
        guard !alreadyQueued else { return }
        queue.async { [self] in
            pendingLock.lock()
            let p = pending
            pending = Pending()
            pendingLock.unlock()
            poll(forceTrack: p.track)
            loadPlaylistIfChanged(force: p.playlist)
        }
    }

    private struct Pending { var queued = false, track = false, playlist = false }
    private var pending = Pending()
    private let pendingLock = NSLock()

    private func poll(forceTrack: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        guard isRunning else {
            if bg.running || bg.track != nil {
                bg = MusicState(running: false, permission: bg.permission)
                publish()
            }
            return
        }
        bg.running = true
        if bg.permission != .granted {
            bg.permission = ae.requestPermission() == nil ? .granted : .denied
            if bg.permission == .denied { publish(); return }
        }
        do {
            let ps = try ae.get(AppleEventClient.property("pPlS"))?.enumCodeValue
            bg.playState = ps == fourCC("kPSP") || ps == fourCC("kPSF") || ps == fourCC("kPSR") ? .playing : ps == fourCC("kPSp") ? .paused : .stopped
            bg.position = (try? ae.get(AppleEventClient.property("pPos")))?.double ?? 0
            bg.positionAt = ProcessInfo.processInfo.systemUptime
            bg.volume = try ae.get(AppleEventClient.property("pVol"))?.int ?? bg.volume
            bg.shuffle = try ae.get(AppleEventClient.property("pShE"))?.booleanValue ?? bg.shuffle
            let rp = try ae.get(AppleEventClient.property("pRpt"))?.enumCodeValue
            bg.repeatMode = rp == fourCC("kRp1") ? .one : rp == fourCC("kAll") ? .all : .off

            let currentTrack = AppleEventClient.property("pTrk")
            if let pid = (try? ae.get(AppleEventClient.property("pPIS", of: currentTrack)))?.string {
                if forceTrack || pid != bg.track?.persistentID || now - lastTrackFetch > 15,
                   let r = try? ae.get(AppleEventClient.property("pALL", of: currentTrack)) {
                    lastTrackFetch = now
                    bg.track = NowPlaying(persistentID: pid, title: r["pnam"]?.string ?? "", artist: r["pArt"]?.string ?? "",
                                          album: r["pAlb"]?.string ?? "", genre: r["pGen"]?.string ?? "", year: r["pYr "]?.int ?? 0,
                                          kind: r["pKnd"]?.string ?? "", duration: r["pDur"]?.double ?? 0,
                                          bitRate: r["pBRt"]?.int ?? 0, sampleRate: r["pSRt"]?.int ?? 0,
                                          trackEQ: r["pEQp"]?.string ?? "", favorited: r["pLov"]?.booleanValue ?? false)
                }
            } else {
                bg.track = bg.playState == .stopped ? nil : trackFromBroadcast()
            }
            bg.permission = .granted
        } catch AppleEventError.notPermitted {
            bg.permission = .denied
        } catch AppleEventError.notRunning {
            bg.running = false
        } catch {}
        publish()
    }

    private func trackFromBroadcast() -> NowPlaying? {
        let b = broadcast
        guard let name = b["Name"] as? String, (b["Player State"] as? String) != "Stopped" else { return nil }
        var t = NowPlaying()
        if let n = b["PersistentID"] as? NSNumber { t.persistentID = String(format: "%016llX", UInt64(bitPattern: n.int64Value)) }
        t.title = name
        t.artist = b["Artist"] as? String ?? ""
        t.album = b["Album"] as? String ?? ""
        t.genre = b["Genre"] as? String ?? ""
        t.year = (b["Year"] as? NSNumber)?.intValue ?? 0
        t.duration = ((b["Total Time"] as? NSNumber)?.doubleValue ?? 0) / 1000
        return t
    }

    private func publish() {
        let s = bg
        DispatchQueue.main.async { [self] in
            guard s != state else { return }
            if s.playState != state.playState || s.track?.persistentID != state.track?.persistentID {
                musicLog.notice("state: \(String(describing: s.playState), privacy: .public) track=\(s.track?.title ?? "-", privacy: .public) kbps=\(s.track?.bitRate ?? 0) hz=\(s.track?.sampleRate ?? 0)")
            }
            state = s
            onState.forEach { $0(s) }
        }
    }

    private func loadPlaylistIfChanged(force: Bool) {
        guard bg.running, bg.permission == .granted else { return }
        let pl = AppleEventClient.property("pPla")
        guard let pid = (try? ae.get(AppleEventClient.property("pPIS", of: pl)))?.string else {
            // Playing from the Apple Music catalog: Music doesn't share that queue, so show the song on its own.
            let single = bg.track.map { t in
                PlaylistSnapshot(name: "", titles: [t.title], artists: [t.artist], durations: [t.duration], persistentIDs: [t.persistentID])
            } ?? PlaylistSnapshot()
            if single != lastPublishedPlaylist { bgPlaylistPID = ""; publishPlaylist(single) }
            return
        }
        let trackMissing = bg.track.map { t in !bgPlaylistPIDs.contains(t.persistentID) } ?? false
        guard force || pid != bgPlaylistPID || trackMissing else { return }
        bgPlaylistPID = pid
        let tracks = AppleEventClient.every("cTrk", of: pl)
        func list(_ code: String) -> [NSAppleEventDescriptor] {
            (try? ae.get(AppleEventClient.property(code, of: tracks)))?.items ?? []
        }
        var snap = PlaylistSnapshot()
        snap.persistentID = pid
        snap.id = (try? ae.get(AppleEventClient.property("ID  ", of: pl)))?.int ?? 0
        snap.name = (try? ae.get(AppleEventClient.property("pnam", of: pl)))?.string ?? ""
        let cls = (try? ae.get(AppleEventClient.property("pcls", of: pl)))?.typeCodeValue
        let smart = (try? ae.get(AppleEventClient.property("pSmt", of: pl)))?.booleanValue ?? true
        let special = (try? ae.get(AppleEventClient.property("pSpK", of: pl)))?.enumCodeValue
        snap.editable = cls == fourCC("cUsP") && !smart && special == fourCC("kNon")
        snap.titles = list("pnam").map { $0.string ?? "" }
        snap.artists = list("pArt").map { $0.string ?? "" }
        snap.durations = list("pDur").map { $0.double ?? 0 }
        snap.persistentIDs = list("pPIS").map { $0.string ?? "" }
        let n = snap.titles.count
        guard snap.artists.count == n, snap.durations.count == n, snap.persistentIDs.count == n else { return }
        musicLog.notice("playlist: \(snap.name, privacy: .public) id=\(snap.id) tracks=\(n) editable=\(snap.editable)")
        bgPlaylistPIDs = Set(snap.persistentIDs)
        publishPlaylist(snap)
    }

    private var lastPublishedPlaylist = PlaylistSnapshot()
    private func publishPlaylist(_ snap: PlaylistSnapshot) {
        lastPublishedPlaylist = snap
        DispatchQueue.main.async { [self] in
            playlist = snap
            onPlaylist.forEach { $0(snap) }
        }
    }

    /// Fixed state for `--render` snapshots.
    func injectDemoState() {
        let now = ProcessInfo.processInfo.systemUptime
        state = MusicState(running: true, permission: .granted, playState: .playing,
                           track: NowPlaying(persistentID: "2", title: "Gymnopedie No. 1", artist: "Erik Satie", duration: 185, bitRate: 256, sampleRate: 44100),
                           position: 63, positionAt: now, volume: 72, shuffle: true, repeatMode: .all)
        playlist = PlaylistSnapshot(id: 1, persistentID: "P", name: "Piano",
                                    titles: ["Clair de Lune", "Gymnopedie No. 1", "Nocturne Op. 9 No. 2", "Fur Elise"],
                                    artists: ["Claude Debussy", "Erik Satie", "Frederic Chopin", "Ludwig van Beethoven"],
                                    durations: [303, 185, 273, 175], persistentIDs: ["1", "2", "3", "4"])
    }

    // MARK: Commands

    private func command(_ body: @escaping () throws -> Void) {
        queue.async { [self] in
            do { try body() } catch { musicLog.error("command failed: \(String(describing: error), privacy: .public)") }
            poll(forceTrack: true)
        }
    }

    func playPause() { launchingIfNeeded { try self.ae.send("hook", "PlPs") } }
    func play() { launchingIfNeeded { try self.ae.send("hook", "Play") } }
    func pause() { command { try self.ae.send("hook", "Paus") } }
    func stop() { command { try self.ae.send("hook", "Stop") } }
    func next() { command { try self.ae.send("hook", "Next") } }
    func previous() { command { try self.ae.send("hook", "Prev") } }
    func seek(to seconds: Double) {
        command { try self.ae.set(AppleEventClient.property("pPos"), to: NSAppleEventDescriptor(double: max(0, seconds))) }
    }
    func setVolume(_ v: Int) {
        command { try self.ae.set(AppleEventClient.property("pVol"), to: NSAppleEventDescriptor(int32: Int32(max(0, min(100, v))))) }
    }
    func setShuffle(_ on: Bool) { command { try self.ae.set(AppleEventClient.property("pShE"), to: NSAppleEventDescriptor(boolean: on)) } }
    func setRepeat(_ mode: RepeatMode) {
        let code = mode == .one ? "kRp1" : mode == .all ? "kAll" : "kRpO"
        command { try self.ae.set(AppleEventClient.property("pRpt"), to: NSAppleEventDescriptor(enumCode: fourCC(code))) }
    }
    func playTrack(index: Int, playlistID: Int) {
        command {
            let pl = AppleEventClient.element("cPly", id: playlistID)
            try self.ae.send("hook", "Play", direct: AppleEventClient.element("cTrk", index: index + 1, of: pl))
        }
    }
    func playPlaylist(id: Int) { command { try self.ae.send("hook", "Play", direct: AppleEventClient.element("cPly", id: id)) } }

    func setFavorite(_ on: Bool) {
        command { try self.ae.set(AppleEventClient.property("pLov", of: AppleEventClient.property("pTrk")), to: NSAppleEventDescriptor(boolean: on)) }
    }

    /// Adds the playing song to one of the user's playlists.
    func addCurrentTrack(toPlaylist id: Int) {
        command { try self.ae.send("core", "clon", direct: AppleEventClient.property("pTrk"), params: ["insh": AppleEventClient.element("cPly", id: id)]) }
    }

    /// Removes songs from the current playlist (never from the library): only for the user's own plain playlists, and only
    /// where the song at each position is still the one that was shown.
    func removeTracks(_ items: [(index: Int, persistentID: String)], fromPlaylist id: Int) {
        queue.async { [self] in
            guard bgPlaylistPID == lastPublishedPlaylist.persistentID, lastPublishedPlaylist.editable, lastPublishedPlaylist.id == id else { return }
            let pl = AppleEventClient.element("cUsP", id: id)
            for item in items.sorted(by: { $0.index > $1.index }) {
                let track = AppleEventClient.element("cTrk", index: item.index + 1, of: pl)
                guard (try? ae.get(AppleEventClient.property("pPIS", of: track)))?.string == item.persistentID else { continue }
                do { try ae.send("core", "delo", direct: track) } catch { musicLog.error("remove failed: \(String(describing: error), privacy: .public)") }
            }
            loadPlaylistIfChanged(force: true)
        }
    }

    func fetchPlaylists(_ done: @escaping ([PlaylistRef]) -> Void) {
        queue.async { [self] in
            var refs: [PlaylistRef] = []
            for cls in ["cUsP", "cSuP"] {
                let all = AppleEventClient.every(cls)
                let names = (try? ae.get(AppleEventClient.property("pnam", of: all)))?.items ?? []
                let ids = (try? ae.get(AppleEventClient.property("ID  ", of: all)))?.items ?? []
                let kinds = (try? ae.get(AppleEventClient.property("pSpK", of: all)))?.items ?? []
                for i in 0..<min(names.count, ids.count) {
                    if i < kinds.count, kinds[i].enumCodeValue != fourCC("kNon") { continue }
                    if let n = names[i].string, let id = ids[i].int { refs.append(PlaylistRef(id: id, name: n)) }
                }
            }
            DispatchQueue.main.async { done(refs) }
        }
    }

    /// The user's own plain playlists (the ones a song can be added to).
    func fetchEditablePlaylists(_ done: @escaping ([PlaylistRef]) -> Void) {
        queue.async { [self] in
            let all = AppleEventClient.every("cUsP")
            let names = (try? ae.get(AppleEventClient.property("pnam", of: all)))?.items ?? []
            let ids = (try? ae.get(AppleEventClient.property("ID  ", of: all)))?.items ?? []
            let smart = (try? ae.get(AppleEventClient.property("pSmt", of: all)))?.items ?? []
            let kinds = (try? ae.get(AppleEventClient.property("pSpK", of: all)))?.items ?? []
            var refs: [PlaylistRef] = []
            for i in 0..<min(names.count, ids.count, smart.count, kinds.count) where !smart[i].booleanValue && kinds[i].enumCodeValue == fourCC("kNon") {
                if let n = names[i].string, let id = ids[i].int { refs.append(PlaylistRef(id: id, name: n)) }
            }
            DispatchQueue.main.async { done(refs) }
        }
    }

    /// Selects the playing song in Music's window and brings Music forward.
    func revealCurrentTrack() {
        command { try self.ae.send("hook", "Revl", direct: AppleEventClient.property("pTrk")) }
        revealMusic()
    }

    func revealMusic() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    /// Play-type commands start Music if it isn't running, without bringing it to the front.
    private func launchingIfNeeded(_ body: @escaping () throws -> Void) {
        guard !isRunning, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleID) else {
            command(body)
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: config) { [self] _, _ in
            queue.async { [self] in
                for _ in 0..<40 {
                    if (try? body()) != nil { break }
                    Thread.sleep(forTimeInterval: 0.25)
                }
                poll(forceTrack: true)
                loadPlaylistIfChanged(force: true)
            }
        }
    }
}
