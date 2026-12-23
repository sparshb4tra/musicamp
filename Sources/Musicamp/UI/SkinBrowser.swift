import AppKit
import SwiftUI

/// Every skin in the Winamp Skin Museum: search it, or scroll through it in the museum's own order.
@MainActor
final class MuseumModel: ObservableObject {
    @Published var query = ""
    @Published var showNSFW: Bool
    @Published private(set) var skins: [MuseumSkin] = []
    @Published private(set) var loading = false
    @Published private(set) var failed = false
    @Published private(set) var downloading: String?
    @Published var current: String?
    private var consumed = 0
    private var exhausted = false
    private var generation = 0
    private static let pageSize = 60

    init(showNSFW: Bool) { self.showNSFW = showNSFW }

    func reload() async {
        generation += 1
        consumed = 0
        exhausted = false
        skins = []
        await loadMore(gen: generation)
    }

    /// The last cell coming into view loads the next page. The load runs in its own task, so scrolling the cell
    /// away again doesn't cancel it.
    func cellAppeared(_ skin: MuseumSkin) {
        guard skin.id == skins.last?.id, !loading, !exhausted else { return }
        let gen = generation
        Task { await loadMore(gen: gen) }
    }

    private func loadMore(gen: Int) async {
        loading = true
        failed = false
        defer { if gen == generation { loading = false } }
        do {
            let page = try await SkinMuseum.fetch(query: query, offset: consumed, count: Self.pageSize, nsfw: showNSFW)
            guard gen == generation else { return }
            consumed += page.count
            exhausted = page.count < Self.pageSize
            let known = Set(skins.map(\.id))
            skins += page.filter { !known.contains($0.id) && (showNSFW || $0.nsfw != true) }
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
            // A new search replaced this one.
        } catch {
            if gen == generation { failed = true }
        }
    }

    /// Shows a spinner on the skin while `action` downloads it.
    func use(_ skin: MuseumSkin, _ action: (MuseumSkin) async -> Void) async {
        downloading = skin.id
        await action(skin)
        if downloading == skin.id { downloading = nil }
    }
}

struct SkinBrowserView: View {
    @ObservedObject var model: MuseumModel
    let total: Int
    let apply: (MuseumSkin) async -> Void
    let keep: (MuseumSkin) async -> Void
    let random: () -> Void
    let nsfwChanged: (Bool) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(total > 0 ? "Search \(total.formatted()) skins" : "Search the Skin Museum", text: $model.query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                    if model.loading { ProgressView().controlSize(.small) }
                }
                .padding(8)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                Button(action: random) { Label("Random", systemImage: "shuffle") }
                    .help("Switch to a random skin from the whole museum (⌘R)")
                Toggle("NSFW", isOn: $model.showNSFW)
                    .toggleStyle(.checkbox)
                    .help("Include the skins the museum flags as not safe for work")
            }
            .padding(12)

            if model.failed {
                HStack {
                    Text("Couldn't reach the Skin Museum.").foregroundStyle(.secondary)
                    Button("Try Again") { Task { await model.reload() } }
                }
                .padding(.bottom, 8)
            } else if !model.loading, model.skins.isEmpty, !model.query.isEmpty {
                Text("No skins match \u{201C}\(model.query)\u{201D}.").foregroundStyle(.secondary).padding(.bottom, 8)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 14)], spacing: 18) {
                    ForEach(model.skins) { skin in
                        SkinCell(skin: skin, downloading: model.downloading == skin.id, current: model.current == skin.md5)
                            .onTapGesture { Task { await model.use(skin, apply) } }
                            .contextMenu {
                                Button("Add to My Skins") { Task { await model.use(skin, keep) } }
                                Button("Open in the Skin Museum") {
                                    let name = skin.filename.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? skin.filename
                                    if let url = URL(string: "https://skins.webamp.org/skin/\(skin.md5)/\(name)/") { NSWorkspace.shared.open(url) }
                                }
                            }
                            .onAppear { model.cellAppeared(skin) }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
            }
        }
        .frame(minWidth: 560, minHeight: 420)
        .task(id: model.query) {
            try? await Task.sleep(for: .milliseconds(model.query.isEmpty ? 0 : 350))
            guard !Task.isCancelled else { return }
            await model.reload()
        }
        .onChange(of: model.showNSFW) { _, on in
            nsfwChanged(on)
            Task { await model.reload() }
        }
    }
}

private struct SkinCell: View {
    let skin: MuseumSkin
    let downloading: Bool
    let current: Bool
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 6) {
            AsyncImage(url: skin.screenshot_url) { phase in
                if let image = phase.image {
                    image.interpolation(.none).resizable().aspectRatio(275.0 / 348.0, contentMode: .fit)
                } else {
                    Rectangle().fill(.quaternary).aspectRatio(275.0 / 348.0, contentMode: .fit)
                }
            }
            .overlay {
                if downloading { ProgressView().controlSize(.large) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay {
                if current { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accentColor, lineWidth: 3) }
            }
            .shadow(color: .black.opacity(hovering ? 0.35 : 0.15), radius: hovering ? 8 : 3, y: 2)
            .scaleEffect(hovering ? 1.02 : 1)
            .animation(.easeOut(duration: 0.15), value: hovering)
            Text(skin.name).font(.caption).lineLimit(1).truncationMode(.middle).foregroundStyle(current ? .primary : .secondary)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help(skin.name)
    }
}

private final class BrowserWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        // ⌘W closes the browser. In the Winamp windows it rolls the window up, as Ctrl+W does in Winamp.
        if flags == .command, event.charactersIgnoringModifiers == "w" {
            performClose(nil)
            return true
        }
        // ⌘← and ⌘→ move the cursor in the search field instead of changing the song.
        if flags.contains(.command), event.specialKey == .leftArrow || event.specialKey == .rightArrow, let editor = firstResponder as? NSTextView {
            editor.keyDown(with: event)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
final class SkinBrowserController {
    private let window: NSWindow
    private let model: MuseumModel

    init(app: AppModel) {
        model = MuseumModel(showNSFW: app.settings.showNSFWSkins)
        window = BrowserWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 640), styleMask: [.titled, .closable, .resizable, .miniaturizable],
                               backing: .buffered, defer: false)
        window.title = "Winamp Skin Museum"
        if app.catalog.total > 0 { window.subtitle = "\(app.catalog.total.formatted()) skins" }
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SkinBrowserView(
            model: model,
            total: app.catalog.total,
            apply: { [weak app] skin in await app?.loadMuseumSkin(skin) },
            keep: { [weak app] skin in await app?.loadMuseumSkin(skin, keep: true) },
            random: { [weak app] in app?.randomSkin() },
            nsfwChanged: { [weak app] on in app?.setShowNSFWSkins(on) }
        ))
        window.center()
    }

    func show(current md5: String?) {
        model.current = md5
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func skinChanged(to md5: String?) { model.current = md5 }
}
