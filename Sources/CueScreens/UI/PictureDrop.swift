import SwiftUI
import UniformTypeIdentifiers

/// One thing dropped from the media browser or from Finder.
enum DroppedItem {
    case command(SlideCommand)           // dragged inside the app
    case file(URL)                       // a file or folder from Finder

    static let types: [UTType] = [.cueScreensCommand, .fileURL]

    /// Reads a drop and hands over what it held, in the order it was dragged. The loads start before this returns,
    /// while the drag's pasteboard is still there.
    static func read(_ providers: [NSItemProvider], then: @escaping @MainActor ([DroppedItem]) -> Void) {
        let found = Found(providers.count)
        let done: @Sendable (Int, DroppedItem?) -> Void = { i, item in
            guard let all = found.put(item, at: i) else { return }
            Task { @MainActor in then(all) }
        }
        for (i, p) in providers.enumerated() {
            if p.hasItemConformingToTypeIdentifier(UTType.cueScreensCommand.identifier) {
                _ = p.loadTransferable(type: SlideCommand.self) { r in done(i, (try? r.get()).map(DroppedItem.command)) }
            } else {
                _ = p.loadObject(ofClass: URL.self) { u, _ in done(i, u.flatMap { $0.isFileURL ? .file($0) : nil }) }
            }
        }
    }

    /// Reads a presentation dragged from the Library, which goes as its id.
    static func presentation(_ provider: NSItemProvider, then: @escaping @MainActor (UUID) -> Void) {
        _ = provider.loadObject(ofClass: String.self) { s, _ in
            guard let id = s.flatMap(UUID.init(uuidString:)) else { return }
            Task { @MainActor in if Store.shared.presentation(id) != nil { then(id) } }
        }
    }

    /// Collects the loads, which finish on any thread and in any order.
    private final class Found: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [DroppedItem?]
        private var left: Int
        init(_ n: Int) { items = Array(repeating: nil, count: n); left = n }
        /// Everything found, once the last one is in.
        func put(_ item: DroppedItem?, at i: Int) -> [DroppedItem]? {
            lock.lock(); defer { lock.unlock() }
            items[i] = item; left -= 1
            return left == 0 ? items.compactMap { $0 } : nil
        }
    }

    /// The media dragged inside the app, and the files from Finder.
    static func split(_ items: [DroppedItem]) -> (media: [MediaRef], files: [URL]) {
        var media: [MediaRef] = [], files: [URL] = []
        for i in items {
            switch i {
            case .command(let c): media += c.allMedia
            case .file(let u): files.append(u)
            }
        }
        return (media, files)
    }
}

/// Pictures dropped on a presentation or a playlist become slides, one each, fitted to the canvas as an import makes
/// them. Files from Finder are copied into the library first, so the slides don't depend on Downloads; pictures from
/// the media browser stay where they are, like any media on a slide.
@MainActor
enum PictureDrop {
    static var store: Store { Store.shared }

    /// The slides for what was dropped: pictures only, a folder's pictures too. From Finder in name order, since a
    /// drag doesn't keep the order shown there; from the browser in the order it lists them.
    static func slides(_ items: [DroppedItem], folder name: String) async throws -> [Slide] {
        let (media, files) = DroppedItem.split(items)
        let dir = store.mediaDir
        let copies: [URL] = try await Task.detached {
            var pictures: [URL] = []
            for u in files {
                if ImageImport.isImage(u) { pictures.append(u) }
                else if (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { pictures += ImageImport.images(in: u) }
            }
            return pictures.isEmpty ? [] : try ImageImport.copies(of: ImageImport.ordered(pictures), named: name, media: dir)
        }.value
        return (media.filter { $0.kind == .image } + copies.map { MediaRef(path: $0.path, kind: .image, loop: false) }).map(ImageImport.slide)
    }

    /// Adds the pictures to a presentation, after a slide or at the end. Returns the new slides' ids.
    @discardableResult
    static func add(_ items: [DroppedItem], to presentationID: UUID, after slideID: UUID? = nil) async -> [UUID] {
        guard let p = store.presentation(presentationID) else { return [] }
        do {
            let ids = SlideClipboard.insert(try await slides(items, folder: p.name), into: presentationID, after: slideID)
            if ids.isEmpty { failed(noPictures); return [] }
            UIState.shared.selectedSlideID = ids.first
            Live.shared.log("Added \(ids.count) picture \(ids.count == 1 ? "slide" : "slides") to \(p.name)")
            return ids
        } catch {
            failed(error.localizedDescription)
            return []
        }
    }

    /// Makes the pictures a presentation in a playlist: at the end of a header's section, or in a placeholder's place.
    /// It is named for the header or placeholder and the service's date, so each week's is easy to tell apart.
    @discardableResult
    static func make(_ items: [DroppedItem], at itemID: UUID, in playlistID: UUID) async -> UUID? {
        guard let pl = store.playlist(playlistID), let item = pl.items.first(where: { $0.id == itemID }) else { return nil }
        let title: String
        switch item.kind {
        case .header(let t), .placeholder(let t): title = t.trimmingCharacters(in: .whitespaces)
        default: return nil
        }
        let name = LibraryBundle.unique((title.isEmpty ? "Pictures" : title) + (pl.date.map { " · " + day.string(from: $0) } ?? ""),
                                        taken: Set(store.presentations.map { $0.name.lowercased() }))
        do {
            let made = try await slides(items, folder: name)
            guard !made.isEmpty else { failed(noPictures); return nil }
            let p = ImageImport.deck(name, made)
            store.update(p)
            store.editShow { s in
                guard let i = s.playlists.firstIndex(where: { $0.id == playlistID }),
                      let at = s.playlists[i].items.firstIndex(where: { $0.id == itemID }) else { return }
                if s.playlists[i].items[at].isPlaceholder {
                    s.playlists[i].items[at].kind = .presentation(p.id)
                } else {
                    let end = s.playlists[i].items[(at + 1)...].firstIndex { $0.isHeader } ?? s.playlists[i].items.count
                    s.playlists[i].items.insert(PlaylistItem(kind: .presentation(p.id)), at: end)
                }
            }
            Live.shared.log("Made \(name) from \(made.count) pictures")
            return p.id
        } catch {
            failed(error.localizedDescription)
            return nil
        }
    }

    private static let day: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d MMMM yyyy"
        return f
    }()

    private static let noPictures = "Only pictures become slides of their own. Drop a video or a sound on a slide to play it with that slide."

    static func failed(_ text: String) {
        let a = NSAlert()
        a.messageText = "The files could not be added"
        a.informativeText = text
        a.runModal()
    }
}

/// Files dropped on a folder shown in the media browser.
enum FolderDrop {
    /// Copies pictures, videos, sounds and folders into a folder on this Mac. The originals stay, and nothing there is
    /// replaced: a name already taken gets a number. Returns the copies, and why any didn't make it.
    static func copy(_ sources: [URL], into folder: URL) -> (copies: [URL], failed: [String]) {
        let fm = FileManager.default
        var copies: [URL] = [], failed: [String] = []
        for src in sources {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: src.path, isDirectory: &isDir) else { failed.append("\(src.lastPathComponent) is no longer there."); continue }
            guard isDir.boolValue || MediaRef.from(url: src) != nil else { failed.append("\(src.lastPathComponent) is not a picture, video or sound."); continue }
            let from = src.resolvingSymlinksInPath().path, to = folder.resolvingSymlinksInPath().path
            if src.deletingLastPathComponent().resolvingSymlinksInPath().path == to || from == to { continue }     // already here
            if isDir.boolValue, to.hasPrefix(from + "/") { failed.append("\(src.lastPathComponent) can't go inside itself."); continue }
            do {
                let dest = ImageImport.free(src.lastPathComponent, in: folder)
                try fm.copyItem(at: src, to: dest)
                copies.append(dest)
            } catch { failed.append("\(src.lastPathComponent): \(error.localizedDescription)") }
        }
        return (copies, failed)
    }
}

/// Takes pictures dropped anywhere on a view, saying what they will become while they hover.
struct TakesPictures: ViewModifier {
    var hint: String
    var gate: () -> Bool
    /// For a row in a list, which is offered every drag before the list is: what to do with a presentation from the Library.
    var presentation: (@MainActor (UUID) -> Void)?
    var perform: @MainActor ([DroppedItem]) -> Void
    @State private var over = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if over {
                    RoundedRectangle(cornerRadius: Signal.rSM).strokeBorder(Signal.accent, lineWidth: 2)
                        .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(Signal.accent.opacity(0.12)))
                        .overlay(alignment: .trailing) {
                            if !hint.isEmpty { 
                                Label(hint, systemImage: "photo.stack").font(Signal.sans(11, .semibold)).foregroundStyle(Signal.ink).lineLimit(1)
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(Capsule().fill(Signal.surfaceRaised))
                                    .overlay(Capsule().strokeBorder(Signal.accent, lineWidth: 1))
                                    .padding(.trailing, 8)
                            }
                        }
                        .allowsHitTesting(false)
                }
            }
            .onDrop(of: DroppedItem.types + (presentation == nil ? [] : [.utf8PlainText]),
                    delegate: Drop(over: $over, gate: gate, presentation: presentation, perform: perform))
    }

    private struct Drop: DropDelegate {
        @Binding var over: Bool
        var gate: () -> Bool
        var presentation: (@MainActor (UUID) -> Void)?
        var perform: @MainActor ([DroppedItem]) -> Void

        private func pictures(_ info: DropInfo) -> Bool { info.hasItemsConforming(to: DroppedItem.types) }
        func validateDrop(info: DropInfo) -> Bool { pictures(info) || (presentation != nil && info.hasItemsConforming(to: [.utf8PlainText])) }
        func dropEntered(info: DropInfo) { over = pictures(info) }
        func dropExited(info: DropInfo) { over = false }
        func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .copy) }
        func performDrop(info: DropInfo) -> Bool {
            over = false
            if !pictures(info), let presentation {
                for p in info.itemProviders(for: [.utf8PlainText]) { DroppedItem.presentation(p, then: presentation) }
                return true
            }
            guard gate() else { return false }
            DroppedItem.read(info.itemProviders(for: DroppedItem.types), then: perform)
            return true
        }
    }
}

extension View {
    func takesPictures(_ hint: String, gate: @escaping () -> Bool, presentation: (@MainActor (UUID) -> Void)? = nil,
                       perform: @escaping @MainActor ([DroppedItem]) -> Void) -> some View {
        modifier(TakesPictures(hint: hint, gate: gate, presentation: presentation, perform: perform))
    }
}
