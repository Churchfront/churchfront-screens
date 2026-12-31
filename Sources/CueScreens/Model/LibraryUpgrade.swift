import Foundation
import AppKit

/// The library's stored format has a version, and an older library is upgraded one step at a time when it is
/// opened. The steps work on the raw JSON, before any of it is decoded, so a key can be renamed or moved without
/// the old name being dropped on the way in.
///
/// The version is `schemaVersion` in show.json. A library without one is version 0. It is kept there, not in a file
/// of its own, because show.json already goes wherever the library goes (a move, a backup, a restore), it is written
/// in one piece, and a copy of the app from before versions drops the key when it saves, so what that copy wrote is
/// upgraded again instead of being taken for the new format.
///
/// The order on disk: the steps run in memory, the original files are copied into Backups, a small marker file is
/// written, then the changed presentations, then show.json with the new version, then the marker goes. A marker
/// found at launch means that was cut short: the originals are put back from the backup and the upgrade starts over.
enum LibraryUpgrade {
    static let versionKey = "schemaVersion"
    static let markerName = ".upgrading"

    /// What a step works on: show.json, and each presentation by its file name.
    struct Contents {
        var show: [String: Any]
        var presentations: [String: [String: Any]]
    }

    /// One step, from the version that is its place in `steps` to the next.
    struct Step {
        var what: String
        var run: (inout Contents) throws -> Void
    }

    /// Every step, oldest first. Only ever add to the end. CONTRIBUTING.md, "Changing the stored format", says when
    /// a step is needed and what it has to look out for.
    static let steps: [Step] = [
        Step(what: "The library starts recording its version.") { _ in }
    ]
    /// The version this copy of the app reads and writes.
    static var current: Int { steps.count }

    /// Why a library is open without saving.
    enum Refusal: Equatable {
        case newer(Int, app: Int)
        case unreadable(String)
        case backupFailed(String)
        case upgradeFailed(String)

        var title: String {
            switch self {
            case .newer: tr("This library was saved by a newer version of Churchfront Screens")
            case .unreadable: tr("Your library couldn't be read")
            case .backupFailed: tr("Your library couldn't be backed up before upgrading it")
            case .upgradeFailed: tr("Your library couldn't be upgraded")
            }
        }
        var message: String {
            switch self {
            case .newer(let v, let app):
                tr("The library is version \(v) and this copy of the app knows up to version \(app). Update Churchfront Screens to work on it. You can open it here without saving: some things may be missing, and nothing you change is kept.")
            case .unreadable(let why):
                tr("\(why) It may be a permission, a drive problem or a cloud file that hasn't downloaded. You can open it without saving, so nothing is written over; nothing you change is kept.")
            case .backupFailed(let why):
                tr("This version of the app stores the library a little differently, and it copies your library first. That copy failed: \(why) Nothing was changed. Check for free space and that the library's Backups folder can be written to, then open it again. You can open it without saving; nothing you change is kept.")
            case .upgradeFailed(let why):
                tr("\(why) You can open it without saving; nothing you change is kept.")
            }
        }
    }

    enum Failure: LocalizedError {
        case newer(Int), step(Int, String), notStorable(Int), unreadable(String), noBackup(String)
        var errorDescription: String? {
            switch self {
            case .newer(let v): tr("It was made by a newer version of Churchfront Screens (format \(v)). Update the app to use it.")
            case .step(let from, let why): tr("The upgrade from version \(from) to \(from + 1) failed: \(why)")
            case .notStorable(let from): tr("The upgrade from version \(from) to \(from + 1) gave something that can't be stored.")
            case .unreadable(let what): tr("\(what) couldn't be read.")
            case .noBackup(let why): tr("A backup of the library as it is now couldn't be made first. \(why)")
            }
        }
    }

    /// The library's own files, as bytes.
    struct Files {
        var show: Data?
        var presentations: [String: Data] = [:]
        /// Presentation files that are there but couldn't be read from the disk.
        var unread: [String] = []
    }

    // MARK: Reading

    private static func object(_ d: Data?) -> [String: Any]? {
        d.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
    }

    /// The version a show.json says it is. A damaged one is searched for the number, so one from a newer copy
    /// of the app is still known for what it is.
    static func version(ofShow data: Data?) -> Int {
        guard let data else { return 0 }
        if let o = object(data) { return max(0, (o[versionKey] as? NSNumber)?.intValue ?? 0) }
        let text = String(decoding: data, as: UTF8.self)
        guard let r = text.range(of: "\"\(versionKey)\"\\s*:\\s*[0-9]+", options: .regularExpression) else { return 0 }
        return Int(text[r].drop { $0 != ":" }.filter(\.isNumber)) ?? 0
    }

    /// The files in a library or backup folder. Throws when show.json or the Presentations folder is there but
    /// can't be read; one presentation that can't is only listed.
    static func read(_ root: URL) throws -> Files {
        let show = root.appendingPathComponent("show.json")
        var out = try readPresentations(root)
        if FileManager.default.fileExists(atPath: show.path) { out.show = try Data(contentsOf: show) }
        return out
    }

    private static func readPresentations(_ root: URL) throws -> Files {
        let fm = FileManager.default
        var out = Files()
        let dir = root.appendingPathComponent("Presentations")
        guard fm.fileExists(atPath: dir.path) else { return out }
        for f in try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        where f.pathExtension == "json" && !f.lastPathComponent.hasPrefix(".") {        // "._" files belong to external drives
            if let d = try? Data(contentsOf: f) { out.presentations[f.lastPathComponent] = d } else { out.unread.append(f.lastPathComponent) }
        }
        out.unread.sort()
        return out
    }

    // MARK: The steps

    private static func encoded(_ o: [String: Any], from: Int) throws -> Data {
        // The serializer raises an exception Swift can't catch for anything that isn't JSON.
        guard JSONSerialization.isValidJSONObject(o) else { throw Failure.notStorable(from) }
        return try JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys])
    }

    private static func apply(_ steps: [Step], from: Int, to c: inout Contents) throws {
        for i in from..<steps.count {
            let names = Set(c.presentations.keys)
            do { try steps[i].run(&c) } catch { throw Failure.step(i, error.localizedDescription) }
            // Putting a library back only knows the files that were there, so a step can't add or remove any.
            guard Set(c.presentations.keys) == names else { throw Failure.step(i, "a step may not add or remove presentations") }
        }
    }

    /// The files upgraded to the newest version, in memory. Only what a step changed gets new bytes; a file that
    /// isn't JSON is passed over as it is.
    static func upgraded(_ files: Files, steps: [Step] = steps) throws -> Files {
        let from = version(ofShow: files.show)
        guard from <= steps.count else { throw Failure.newer(from) }
        guard from < steps.count else { return files }
        let show = object(files.show)
        let was = Contents(show: show ?? [:], presentations: files.presentations.compactMapValues { object($0) })
        var c = was
        try apply(steps, from: from, to: &c)
        var out = files
        for (name, p) in c.presentations {
            let new = try encoded(p, from: from)
            if try new != encoded(was.presentations[name] ?? [:], from: from) { out.presentations[name] = new }
        }
        if show != nil {
            c.show[versionKey] = steps.count
            out.show = try encoded(c.show, from: from)
        }
        return out
    }

    /// The same for a file of playlists from another Mac (LibraryBundle), which keeps its presentations in a list
    /// beside the lists show.json has.
    static func upgradedBundle(_ data: Data, steps: [Step] = steps) throws -> Data {
        guard var o = object(data) else { throw Failure.unreadable(tr("The file")) }
        let from = version(ofShow: data)
        guard from <= steps.count else { throw Failure.newer(from) }
        guard from < steps.count else { return data }
        var list = o["presentations"] as? [Any] ?? []
        o["presentations"] = nil
        var c = Contents(show: o, presentations: [:])
        for (i, p) in list.enumerated() { if let p = p as? [String: Any] { c.presentations[String(i)] = p } }
        try apply(steps, from: from, to: &c)
        for (i, p) in c.presentations { if let i = Int(i) { list[i] = p } }
        c.show["presentations"] = list
        c.show[versionKey] = steps.count
        return try encoded(c.show, from: from)
    }

    // MARK: Opening a library

    struct Opened {
        var files = Files()
        /// Set when nothing may be saved over this library.
        var refusal: Refusal?
        /// The backup of the files as they were, made because this open is going to change them.
        var originals: URL?
        /// For the operator.
        var tell: [String] = []
        /// For the activity log.
        var log: [String] = []
    }

    private struct Marker: Codable { var backup: String; var to: Int }

    /// Reads the library in `root`, upgrading it when it is older. Without `canWrite` (the screens engine, a library
    /// another Mac has open) the upgrade is in memory only and the disk is left alone.
    static func open(_ root: URL, canWrite: Bool, steps: [Step] = steps) -> Opened {
        let fm = FileManager.default
        var o = Opened()
        do { o.files = try read(root) } catch {
            o.refusal = .unreadable(error.localizedDescription)
            // Whatever does read is shown.
            o.files = (try? readPresentations(root)) ?? Files()
            o.files.show = try? Data(contentsOf: root.appendingPathComponent("show.json"))
            return o
        }
        let marker = root.appendingPathComponent(markerName)
        if canWrite, fm.fileExists(atPath: marker.path) {
            do { try finishInterrupted(marker, root, &o) } catch {
                o.refusal = .upgradeFailed(tr("An earlier upgrade was interrupted, and the library couldn't be put back as it was: \(error.localizedDescription) The original is in the library's Backups folder."))
            }
        }
        if o.files.show == nil && o.files.presentations.isEmpty && o.files.unread.isEmpty { return o }      // a new library
        let from = version(ofShow: o.files.show)
        if from > steps.count { o.refusal = .newer(from, app: steps.count); return o }
        guard from < steps.count else { return o }

        let was = o.files
        do { o.files = try upgraded(was, steps: steps) } catch {
            o.refusal = o.refusal ?? .upgradeFailed(error.localizedDescription + tr(" Nothing was changed."))
            return o
        }
        guard canWrite, o.refusal == nil else { return o }
        let backup: URL
        do { backup = try Backups.keepOriginals(of: root, before: "the upgrade from version \(from) to \(steps.count)") } catch {
            o.refusal = .backupFailed(error.localizedDescription)
            return o
        }
        do {
            try JSONEncoder().encode(Marker(backup: backup.lastPathComponent, to: steps.count)).write(to: marker, options: .atomic)
            for (name, d) in o.files.presentations where d != was.presentations[name] {
                try d.write(to: root.appendingPathComponent("Presentations").appendingPathComponent(name), options: .atomic)
            }
            // Last: from here on the library is the new version.
            if let d = o.files.show, d != was.show { try d.write(to: root.appendingPathComponent("show.json"), options: .atomic) }
            try fm.removeItem(at: marker)
        } catch {
            // Left for the next launch when the originals can't go back now: the marker stays.
            var after = tr("It was put back as it was.")
            do {
                try putBack(backup, in: root)
                if fm.fileExists(atPath: marker.path) { try fm.removeItem(at: marker) }
            } catch { after = tr("It will be put back as it was, from \(backup.lastPathComponent) in the library's Backups folder, the next time it opens.") }
            o.refusal = .upgradeFailed(tr("The upgraded library couldn't be written: \(error.localizedDescription) \(after)"))
            return o
        }
        o.originals = backup
        o.log.append("upgraded from version \(from) to \(steps.count); the files as they were are in Backups, \(backup.lastPathComponent)")
        return o
    }

    /// An upgrade that was cut short: nothing to do when only the marker was left, otherwise the originals go back.
    private static func finishInterrupted(_ marker: URL, _ root: URL, _ o: inout Opened) throws {
        let fm = FileManager.default
        if let m = try? JSONDecoder().decode(Marker.self, from: Data(contentsOf: marker)), version(ofShow: o.files.show) < m.to {
            let backup = Backups.folder(in: root).appendingPathComponent(m.backup)
            if fm.fileExists(atPath: backup.path) {
                // Kept first: an older copy of the app may have been used on it since.
                let kept = try Backups.keepOriginals(of: root, before: "an interrupted upgrade was undone")
                try putBack(backup, in: root)
                o.files = try read(root)
                o.tell.append(tr("The last upgrade of your library was interrupted, so the library was put back from the backup made just before it (\(m.backup)). If you worked on it since then, that work is in the backup \(kept.lastPathComponent)."))
            }
        }
        try fm.removeItem(at: marker)
    }

    /// Writes a backup's files back over the library's. Files the backup doesn't have stay.
    private static func putBack(_ backup: URL, in root: URL) throws {
        let files = try read(backup)
        for (name, d) in files.presentations {
            let f = root.appendingPathComponent("Presentations").appendingPathComponent(name)
            if (try? Data(contentsOf: f)) != d { try d.write(to: f, options: .atomic) }
        }
        let show = root.appendingPathComponent("show.json")
        if let d = files.show, (try? Data(contentsOf: show)) != d { try d.write(to: show, options: .atomic) }
    }
}

/// Collects what lenient decoding leaves out, when a decoder carries one, so the operator can be told and the file
/// kept before it is saved over.
final class DropLog {
    static let key = CodingUserInfoKey(rawValue: "dropLog")!
    private var paths: [String] = []

    static func note(_ decoder: Decoder) {
        (decoder.userInfo[key] as? DropLog)?.paths.append(decoder.codingPath
            .map { k in k.intValue.map { String($0 + 1) } ?? k.stringValue }.joined(separator: " "))
    }

    /// What was left out since the last call, as "playlists 2 items 3". Something inside an entry that was itself
    /// left out isn't listed again.
    func take() -> [String] {
        defer { paths = [] }
        return paths.filter { p in !paths.contains { p != $0 && p.hasPrefix($0 + " ") } }
    }

    /// "2 entries couldn't be read (playlists 2 items 3, macros 1)".
    static func sentence(_ paths: [String]) -> String {
        tr("\(paths.count) \(paths.count == 1 ? "entry" : "entries") couldn't be read (\(paths.prefix(3).joined(separator: ", "))\(paths.count > 3 ? tr(", and more") : ""))")
    }
}

/// What the operator is told once the app is up. Only AppDelegate shows it, so the screens engine and self-tests
/// never do.
@MainActor
enum LibraryNotice {
    /// Set when the operator chose Quit here, so they aren't asked again.
    static var quitting = false

    /// A sheet, not a modal alert: the screens and everything on a timer keep going while it waits.
    static func show(for store: Store) {
        guard store.refusal != nil || !store.unreadNotes.isEmpty else { return }
        let a = NSAlert()
        a.messageText = store.refusal?.title ?? tr("Something in your library needs a look")
        let notes = store.unreadNotes.prefix(6) + (store.unreadNotes.count > 6 ? [tr("And \(store.unreadNotes.count - 6) more, in Settings, Library and Backups.")] : [])
        a.informativeText = ([store.refusal?.message].compactMap { $0 } + notes).joined(separator: "\n\n")
        a.addButton(withTitle: store.refusal == nil ? tr("OK") : tr("Open Without Saving"))
        if store.refusal != nil { a.addButton(withTitle: tr("Quit")) }
        func answer(_ r: NSApplication.ModalResponse) {
            guard r == .alertSecondButtonReturn else { return }
            quitting = true
            NSApp.terminate(nil)
        }
        if let w = NSApp.windows.first(where: { $0.title == "Churchfront Screens" && $0.isVisible }) {
            a.beginSheetModal(for: w) { r in MainActor.assumeIsolated { answer(r) } }
        } else {
            answer(a.runModal())
        }
    }
}
