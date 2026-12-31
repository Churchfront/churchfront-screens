import Foundation
import Observation

/// Automatic backups of the library's own data: show.json and the Presentations folder,
/// never media (a church's slides and settings are often under 1 MB; its media folder can be tens of GB).
/// One a day (and at launch when the last is older than that), the newest 30 kept, in
/// <library>/Backups/<yyyy-MM-dd HH.mm>/.
///
/// The files as they were before an upgrade changed them (LibraryUpgrade) are kept here too, apart from the daily
/// ones: they don't count toward the 30, and the newest 10 of them stay however old they get.
@MainActor
@Observable
final class Backups {
    static let shared = Backups()

    struct Entry: Identifiable, Hashable {
        var id: String { folder.lastPathComponent }
        var folder: URL
        var date: Date
        var presentations: Int
        var note: String
        /// The library's files as they were before the app changed their format or left something out.
        var isOriginal: Bool { note.hasPrefix(Backups.originalNote) }
    }

    private(set) var entries: [Entry] = []
    private(set) var lastError: String?
    static let keep = 30
    static let keepOriginals = 10
    nonisolated static let originalNote = "as it was before "
    static let every: TimeInterval = 20 * 3600
    @ObservationIgnored private var timer: Timer?

    var folder: URL { Self.folder(in: Store.shared.root) }
    nonisolated static func folder(in root: URL) -> URL { root.appendingPathComponent("Backups") }

    nonisolated private static let stamp: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH.mm.ss"; return f
    }()

    /// At launch: a backup if the last is old, then a check every hour.
    func start() {
        guard !Store.readOnly else { return }
        refresh()
        backUpIfDue()
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            MainActor.assumeIsolated { Backups.shared.backUpIfDue() }
        }
    }

    func backUpIfDue() {
        if let last = entries.first?.date, Date().timeIntervalSince(last) < Self.every { return }
        backUp(note: "daily")
    }

    /// Saves what's pending, then copies show.json and Presentations. Returns the new backup's folder.
    @discardableResult
    func backUp(note: String) -> URL? {
        let store = Store.shared
        guard !Store.readOnly else { return nil }
        store.saveNow()
        let dest: URL
        do {
            dest = try Self.copy(store.root, note: note)
            lastError = nil
        } catch {
            lastError = tr("The backup could not be made: \(error.localizedDescription)")
            Live.shared.log("Library: \(lastError!)")
            return nil
        }
        prune()
        refresh()
        return dest
    }

    /// A library's show.json and Presentations as they are on disk, byte for byte, in a new folder in its Backups.
    /// Nothing is saved first. The copy is made under another name and checked against the files before it takes its
    /// own, so a folder that looks like a backup is always a whole one.
    nonisolated static func copy(_ root: URL, note: String) throws -> URL {
        let fm = FileManager.default
        let folder = folder(in: root), making = folder.appendingPathComponent(".making")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        if fm.fileExists(atPath: making.path) { try fm.removeItem(at: making) }      // left by a copy that was cut short
        do {
            try fm.createDirectory(at: making, withIntermediateDirectories: false)
            for name in ["show.json", "Presentations"] {
                // Through a link, so the backup holds the files and not another link to them.
                let src = root.appendingPathComponent(name).resolvingSymlinksInPath()
                if fm.fileExists(atPath: src.path) { try fm.copyItem(at: src, to: making.appendingPathComponent(name)) }
            }
            guard sameFiles(root, making) else { throw LibraryUpgrade.Failure.unreadable(tr("The copy")) }
            try Data(note.utf8).write(to: making.appendingPathComponent("note.txt"))
            // Never the folder of another backup made the same second.
            let stamp = Self.stamp.string(from: Date())
            var dest = folder.appendingPathComponent(stamp)
            var n = 2
            while fm.fileExists(atPath: dest.path) { dest = folder.appendingPathComponent("\(stamp) (\(n))"); n += 1 }
            try fm.moveItem(at: making, to: dest)
            return dest
        } catch {
            try? fm.removeItem(at: making)
            throw error
        }
    }

    /// Keeps the files as they are before `what` changes them. When the last such backup already holds exactly
    /// these files (the app stopped before it got further) that one is used, so trying again doesn't push others out.
    nonisolated static func keepOriginals(of root: URL, before what: String) throws -> URL {
        if let last = list(in: root).first(where: \.isOriginal), sameFiles(root, last.folder) { return last.folder }
        return try copy(root, note: originalNote + what)
    }

    nonisolated private static func sameFiles(_ a: URL, _ b: URL) -> Bool {
        let fm = FileManager.default
        return ["show.json", "Presentations"].allSatisfy { name in
            let x = a.appendingPathComponent(name).resolvingSymlinksInPath().path, y = b.appendingPathComponent(name).resolvingSymlinksInPath().path
            guard fm.fileExists(atPath: x) else { return !fm.fileExists(atPath: y) }
            return fm.contentsEqual(atPath: x, andPath: y)
        }
    }

    /// The newest `keep`, and the newest `keepOriginals` of the ones made before an upgrade; older ones go to the Trash.
    private func prune() {
        for e in Self.expired(Self.list(in: Store.shared.root)) { try? FileManager.default.trashItem(at: e.folder, resultingItemURL: nil) }
    }

    /// Which of these, newest first, are past keeping.
    static func expired(_ all: [Entry]) -> [Entry] {
        Array(all.filter { !$0.isOriginal }.dropFirst(keep)) + Array(all.filter(\.isOriginal).dropFirst(keepOriginals))
    }

    func refresh() { entries = Self.list(in: Store.shared.root) }

    nonisolated static func list(in root: URL) -> [Entry] {
        let fm = FileManager.default
        let dirs = (try? fm.contentsOfDirectory(at: folder(in: root), includingPropertiesForKeys: nil)) ?? []
        return dirs.compactMap { d -> Entry? in
            guard let date = Self.stamp.date(from: String(d.lastPathComponent.prefix(19))) else { return nil }
            let n = ((try? fm.contentsOfDirectory(atPath: d.appendingPathComponent("Presentations").path)) ?? []).filter { $0.hasSuffix(".json") }.count
            let note = (try? String(contentsOf: d.appendingPathComponent("note.txt"), encoding: .utf8)) ?? ""
            return Entry(folder: d, date: date, presentations: n, note: note)
        }
        .sorted { $0.date != $1.date ? $0.date > $1.date : $0.folder.lastPathComponent > $1.folder.lastPathComponent }
    }

    /// Reads a backup back as a library snapshot, and says what in it couldn't be read. One made by an older version
    /// goes through the same steps as an older library, in memory; one from a newer version is refused.
    static func read(_ e: Entry, steps: [LibraryUpgrade.Step] = LibraryUpgrade.steps) throws -> (snapshot: Store.Snapshot, unread: [String]) {
        let files = try LibraryUpgrade.upgraded(LibraryUpgrade.read(e.folder), steps: steps)
        guard let data = files.show else { throw LibraryUpgrade.Failure.unreadable(tr("Its show.json")) }
        let log = DropLog()
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601; dec.userInfo[DropLog.key] = log
        let show = try dec.decode(ShowConfig.self, from: data)
        var unread = log.take()
        unread = unread.isEmpty ? [] : [tr("settings and playlists: ") + DropLog.sentence(unread)]
        var ps: [Presentation] = []
        for (name, d) in files.presentations.sorted(by: { $0.key < $1.key }) {
            guard let p = Store.presentation(from: d, dec) else { unread.append(name); continue }
            let dropped = log.take()
            if !dropped.isEmpty { unread.append("\(p.name): " + DropLog.sentence(dropped)) }
            ps.append(p)
        }
        return (Store.Snapshot(show: show, presentations: ps), unread + files.unread)
    }

    /// Puts a backup in place of the library: a backup of now first, then one undo step. Returns what in the backup
    /// couldn't be read and so didn't come back.
    @discardableResult
    func restore(_ e: Entry) throws -> [String] {
        let (snap, unread) = try Self.read(e)
        guard backUp(note: "before restoring \(e.id)") != nil else {
            throw LibraryUpgrade.Failure.noBackup(Store.readOnly ? tr("The library is open without saving.") : lastError ?? "")
        }
        Store.shared.restoreLibrary(snap, name: tr("Restore backup"))
        Live.shared.log("Library: restored the backup from \(e.id)" + (unread.isEmpty ? "" : ". Not read: " + unread.joined(separator: "; ")))
        refresh()
        return unread
    }
}
