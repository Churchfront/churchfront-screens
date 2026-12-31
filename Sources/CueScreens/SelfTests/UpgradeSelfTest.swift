// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation

/// Library versions and upgrades (LibraryUpgrade), what is kept when something can't be read, and backups from other
/// versions. Runs as part of the main suite (BugfixSelfTest), each check on a small library of its own made in a
/// temporary folder.
@MainActor
enum UpgradeSelfTest {
    typealias Step = LibraryUpgrade.Step
    private static let fm = FileManager.default

    static func run(_ check: (String, Bool) -> Void) {
        upgrades(check)
        steps(check)
        newer(check)
        failures(check)
        interrupted(check)
        unreadable(check)
        dropped(check)
        backups(check)
        bundles(check)
    }

    // MARK: Fixtures

    private static func json(_ o: Any) -> Data { try! JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys]) }
    private static func object(_ d: Data?) -> [String: Any] { d.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:] }

    private static let songID = UUID(), noticeID = UUID()

    /// A library folder as an older copy of the app left it: two presentations, a playlist, a macro, and no version
    /// unless one is given.
    private static func library(version: Int? = nil, _ change: (inout [String: Any]) -> Void = { _ in }) -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cs-upgrade-\(UUID().uuidString)")
        let dir = root.appendingPathComponent("Presentations")
        try! fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        let song = Presentation(id: songID, name: "Test Song", groups: [SlideGroup(name: "Verse", color: .white, slides: [.text("made up line one"), .text("made up line two")])])
        let notice = Presentation(id: noticeID, name: "Test Notice", kind: .announcement, groups: [SlideGroup(name: "A", color: .white, slides: [.text("a made up notice")])])
        for p in [song, notice] { try! enc.encode(p).write(to: dir.appendingPathComponent(p.name + ".json")) }
        var s = ShowConfig()
        s.themes = [Theme(name: "Fixture Theme")]
        s.playlists = [Playlist(name: "Fixture Service", items: [PlaylistItem(kind: .presentation(song.id)), PlaylistItem(kind: .header("Fixture Header"))])]
        s.macros = [Macro(name: "Fixture Macro", actions: [.next])]
        var o = object(try! enc.encode(s))
        o[LibraryUpgrade.versionKey] = version
        change(&o)
        try! json(o).write(to: root.appendingPathComponent("show.json"))
        return root
    }

    /// Every file under `root` with its bytes, folders included.
    private static func contents(_ root: URL) -> [String: Data] {
        var out: [String: Data] = [:]
        for case let p as String in fm.enumerator(atPath: root.path) ?? .init() { out[p] = (try? Data(contentsOf: root.appendingPathComponent(p))) ?? Data() }
        return out
    }
    /// show.json and Presentations only.
    private static func data(_ root: URL) -> [String: Data] { contents(root).filter { $0.key == "show.json" || $0.key.hasPrefix("Presentations") } }

    private static func file(_ root: URL, _ name: String) -> Data? { try? Data(contentsOf: root.appendingPathComponent(name)) }
    private static func version(_ root: URL) -> Int? { object(file(root, "show.json"))[LibraryUpgrade.versionKey] as? Int }

    private static func isWhole(_ s: Store) -> Bool {
        s.presentation(songID)?.groups.first?.slides.map(\.plainText) == ["made up line one", "made up line two"]
            && s.presentation(noticeID)?.kind == .announcement && s.presentations.count == 2
            && s.show.playlists.map(\.name) == ["Fixture Service"] && s.show.playlists[0].items.count == 2
            && s.show.macros.map(\.name) == ["Fixture Macro"] && s.show.macros[0].actions == [.next]
            && s.show.themes.map(\.name) == ["Fixture Theme"]
    }

    /// Changes a presentation and the show, and saves.
    private static func work(_ s: Store) {
        if var p = s.presentation(songID) { p.name = "Changed Song"; s.update(p) }
        s.update(Presentation(name: "Added Song"))
        s.editShow { $0.playlists.append(Playlist(name: "Added Playlist")) }
        s.saveNow()
    }

    private struct Broken: LocalizedError { var errorDescription: String? { "made to fail" } }

    // MARK: Checks

    private static func upgrades(_ check: (String, Bool) -> Void) {
        let root = library(); defer { try? fm.removeItem(at: root) }
        let before = data(root)
        let s = Store(root: root)
        let made = Backups.list(in: root)
        check("up.data.intact", isWhole(s))
        check("up.version.written", version(root) == LibraryUpgrade.current && s.refusal == nil)
        check("up.backup.byteIdentical", made.count == 1 && data(made[0].folder) == before)
        check("up.backup.note", made.first?.isOriginal == true && made.first?.note.contains("upgrade from version 0") == true)
        check("up.marker.gone", !fm.fileExists(atPath: root.appendingPathComponent(LibraryUpgrade.markerName).path))
        check("up.quiet", s.unreadNotes.isEmpty)

        let again = Store(root: root)
        check("up.reopen.noSecondBackup", Backups.list(in: root).count == 1 && isWhole(again))
        work(again)
        let third = Store(root: root)
        check("up.save.keepsVersion", version(root) == LibraryUpgrade.current && third.show.playlists.count == 2
              && third.presentation(songID)?.name == "Changed Song" && Backups.list(in: root).count == 1)

        // A new library starts at the newest version, with nothing to back up.
        let new = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cs-upgrade-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: new) }
        let n = Store(root: new)
        check("up.new.current", version(new) == LibraryUpgrade.current && !n.presentations.isEmpty && Backups.list(in: new).isEmpty)

        // Opened where nothing may be written (the screens engine, or another Mac has it): upgraded in memory only.
        let held = library(); defer { try? fm.removeItem(at: held) }
        let heldBefore = contents(held)
        let was = Store.readOnly
        Store.readOnly = true
        let r = Store(root: held, steps: rename)
        work(r)
        Store.readOnly = was
        check("up.readOnly.untouched", contents(held) == heldBefore)
        check("up.readOnly.upgradedInMemory", r.show.macros.first?.name == "Renamed 1 2")
    }

    /// Two steps where the second needs what the first did: a macro's "name" passes through a key the app doesn't know.
    private static let rename: [Step] = [
        Step(what: "name to label") { c in
            c.show["macros"] = (c.show["macros"] as? [[String: Any]] ?? []).map { m in
                var m = m; m["label"] = "Renamed 1"; m["name"] = nil; return m
            }
            for (f, p) in c.presentations { var p = p; p["title"] = p["name"]; p["name"] = nil; c.presentations[f] = p }
        },
        Step(what: "label back to name") { c in
            c.show["macros"] = (c.show["macros"] as? [[String: Any]] ?? []).map { m in
                var m = m; m["name"] = (m["label"] as? String).map { $0 + " 2" }; m["label"] = nil; return m
            }
            for (f, p) in c.presentations { var p = p; p["name"] = (p["title"] as? String).map { $0 + " (2)" }; p["title"] = nil; c.presentations[f] = p }
        },
    ]

    private static func steps(_ check: (String, Bool) -> Void) {
        let root = library(); defer { try? fm.removeItem(at: root) }
        let before = data(root)
        let s = Store(root: root, steps: rename)
        check("up.steps.inOrder", s.show.macros.first?.name == "Renamed 1 2" && s.presentation(songID)?.name == "Test Song (2)" && version(root) == 2)
        check("up.steps.backupIsOriginal", Backups.list(in: root).first.map { data($0.folder) == before } == true)

        // Only the steps a library hasn't had.
        var ran: [Int] = []
        let three = (0..<3).map { i in Step(what: "\(i)") { _ in ran.append(i) } }
        let one = library(version: 1); defer { try? fm.removeItem(at: one) }
        _ = Store(root: one, steps: three)
        check("up.steps.onlyMissing", ran == [1, 2] && version(one) == 3)
        ran = []
        _ = Store(root: one, steps: three)
        check("up.steps.once", ran.isEmpty)
    }

    private static func newer(_ check: (String, Bool) -> Void) {
        let root = library(version: LibraryUpgrade.current + 5) { $0["macros"] = [["name": "Fixture Macro"], 42]; $0["fromTheFuture"] = ["a": 1] }
        defer { try? fm.removeItem(at: root) }
        let before = contents(root)
        let s = Store(root: root)
        check("up.newer.refused", s.refusal == .newer(LibraryUpgrade.current + 5, app: LibraryUpgrade.current))
        check("up.newer.shown", s.presentation(songID) != nil && s.show.playlists.count == 1)
        work(s)
        s.delete(noticeID)
        check("up.newer.untouched", contents(root) == before)

        // The same when its show.json is damaged but still says its version.
        let cut = library(); defer { try? fm.removeItem(at: cut) }
        try? Data("{\"playlists\": [], \"schemaVersion\" : \(LibraryUpgrade.current + 1), \"scr".utf8).write(to: cut.appendingPathComponent("show.json"))
        let cutBefore = contents(cut)
        work(Store(root: cut))
        check("up.newer.damaged.untouched", contents(cut) == cutBefore)
    }

    private static func failures(_ check: (String, Bool) -> Void) {
        // A step that fails: nothing is written, not then and not by later saves, and the next launch can try again.
        let root = library(); defer { try? fm.removeItem(at: root) }
        let before = contents(root)
        let s = Store(root: root, steps: [rename[0], Step(what: "breaks") { _ in throw Broken() }])
        work(s)
        check("up.stepFails.untouched", contents(root) == before)
        if case .upgradeFailed(let why)? = s.refusal { check("up.stepFails.told", why.contains("made to fail")) } else { check("up.stepFails.told", false) }
        check("up.stepFails.originalShown", isWhole(s) == false && s.presentation(songID)?.name == "Changed Song")
        check("up.stepFails.triedAgain", Store(root: root, steps: rename).show.macros.first?.name == "Renamed 1 2")
        // One that gives something JSON can't hold, or loses a file, fails the same way.
        let odd = library(); defer { try? fm.removeItem(at: odd) }
        let oddBefore = contents(odd)
        let a = Store(root: odd, steps: [Step(what: "a date") { $0.show["when"] = Date() }])
        let b = Store(root: odd, steps: [Step(what: "drops a file") { $0.presentations["Test Song.json"] = nil }])
        check("up.stepOdd.untouched", a.refusal != nil && b.refusal != nil && contents(odd) == oddBefore)

        // The backup can't be made (a file where the Backups folder goes): nothing is upgraded or saved.
        let full = library(); defer { try? fm.removeItem(at: full) }
        try? Data([1]).write(to: full.appendingPathComponent("Backups"))
        let fullBefore = contents(full)
        let f = Store(root: full, steps: rename)
        work(f)
        check("up.backupFails.untouched", contents(full) == fullBefore)
        if case .backupFailed? = f.refusal { check("up.backupFails.told", true) } else { check("up.backupFails.told", false) }

        // The upgraded files can't be written: put back, and nothing is saved.
        let locked = library(); defer { try? fm.removeItem(at: locked) }
        let lockedBefore = data(locked)
        let dir = locked.appendingPathComponent("Presentations")
        try? fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        let l = Store(root: locked, steps: rename)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        work(l)
        if case .upgradeFailed(let why)? = l.refusal { check("up.writeFails.told", why.contains("put back as it was.")) } else { check("up.writeFails.told", false) }
        check("up.writeFails.putBack", data(locked) == lockedBefore
              && !fm.fileExists(atPath: locked.appendingPathComponent(LibraryUpgrade.markerName).path))
    }

    private static func interrupted(_ check: (String, Bool) -> Void) {
        // Stopped after one presentation was written: show.json still has the old version, and the marker is there.
        let root = library(); defer { try? fm.removeItem(at: root) }
        let before = data(root)
        let backup = try! Backups.keepOriginals(of: root, before: "the upgrade from version 0 to 2")
        let marker = root.appendingPathComponent(LibraryUpgrade.markerName)
        var half = object(file(root, "Presentations/Test Song.json")); half["name"] = "Half Done"
        try? json(half).write(to: root.appendingPathComponent("Presentations/Test Song.json"))
        let halfway = data(root)
        try? json(["backup": backup.lastPathComponent, "to": 2]).write(to: marker)
        let s = Store(root: root, steps: rename)
        check("up.interrupted.redone", s.presentation(songID)?.name == "Test Song (2)" && version(root) == 2 && s.refusal == nil)
        check("up.interrupted.told", s.unreadNotes.contains { $0.contains(backup.lastPathComponent) } && !fm.fileExists(atPath: marker.path))
        let kept = Backups.list(in: root).map { data($0.folder) }
        check("up.interrupted.bothKept", kept.contains(before) && kept.contains(halfway))

        // Stopped after show.json was written: finished, only the marker was left.
        let done = library(version: 2); defer { try? fm.removeItem(at: done) }
        let doneData = data(done)
        let old = try! Backups.keepOriginals(of: done, before: "x")
        try? json(["name": "Not this"]).write(to: old.appendingPathComponent("Presentations/Test Song.json"))
        try? json(["backup": old.lastPathComponent, "to": 2]).write(to: done.appendingPathComponent(LibraryUpgrade.markerName))
        let o = LibraryUpgrade.open(done, canWrite: true, steps: rename)
        check("up.interrupted.finished", o.refusal == nil && o.tell.isEmpty && data(done) == doneData
              && !fm.fileExists(atPath: done.appendingPathComponent(LibraryUpgrade.markerName).path))

        // Trying again with the same files uses the backup already there; one changed byte makes another.
        let twice = library(); defer { try? fm.removeItem(at: twice) }
        func keep() -> String? { try? Backups.keepOriginals(of: twice, before: "x").lastPathComponent }
        let first = keep(), second = keep()
        let f = twice.appendingPathComponent("Presentations/Test Song.json")
        var d = (try? Data(contentsOf: f)) ?? Data([0]); d[d.count - 1] = 32
        try? d.write(to: f)
        let third = keep()
        check("up.backup.reusedOnlyWhenSame", first != nil && first == second && third != nil && third != first)
    }

    private static func unreadable(_ check: (String, Bool) -> Void) {
        let root = library(version: LibraryUpgrade.current); defer { try? fm.removeItem(at: root) }
        let dir = root.appendingPathComponent("Presentations")
        let bad = Data("{ not json".utf8), other = Data("{\"slides\": \"not a presentation\"}".utf8)
        try? bad.write(to: dir.appendingPathComponent("Damaged Song.json"))
        try? other.write(to: dir.appendingPathComponent("Other.json"))
        try? bad.write(to: dir.appendingPathComponent("._Test Song.json"))     // what an external drive leaves beside a file
        let s = Store(root: root)
        let note = s.unreadNotes.joined()
        check("up.unreadable.told", note.contains("Damaged Song.json") && note.contains("Other.json") && !note.contains("._") && isWhole(s))
        // A presentation of the same name, new or renamed, gets a file of its own.
        s.update(Presentation(name: "Damaged Song"))
        if var p = s.presentation(songID) { p.name = "Other"; s.update(p) }
        s.saveNow()
        check("up.unreadable.kept", file(root, "Presentations/Damaged Song.json") == bad && file(root, "Presentations/Other.json") == other)
        check("up.unreadable.besideIt", file(root, "Presentations/Damaged Song 2.json") != nil && file(root, "Presentations/Other 2.json") != nil)
        check("up.unreadable.reopens", Store(root: root).presentations.count == 3)

        // Two files with one id: the later one is used, the other is left alone.
        let two = library(version: LibraryUpgrade.current); defer { try? fm.removeItem(at: two) }
        var copy = object(file(two, "Presentations/Test Song.json")); copy["modified"] = "2001-01-01T00:00:00Z"; copy["name"] = "Older Copy"
        // Read before the one in use and after it: which is used doesn't depend on the order.
        for f in ["A Copy.json", "Z Copy.json"] { try? json(copy).write(to: two.appendingPathComponent("Presentations/" + f)) }
        let t = Store(root: two)
        check("up.twoVersions.newerUsed", isWhole(t) && ["A Copy.json", "Z Copy.json"].allSatisfy { f in t.unreadNotes.contains { $0.contains(f) } })
        work(t)
        check("up.twoVersions.otherKept", ["A Copy.json", "Z Copy.json"].allSatisfy { file(two, "Presentations/" + $0) == json(copy) } && t.presentations.filter { $0.id == songID }.count == 1)

        // A damaged show.json: kept, and the operator told.
        let torn = library(); defer { try? fm.removeItem(at: torn) }
        try? bad.write(to: torn.appendingPathComponent("show.json"))
        let r = Store(root: torn)
        let aside = contents(torn).filter { $0.key.hasPrefix("show.unreadable-") }
        check("up.damagedShow.kept", aside.values.first == bad && r.presentations.count == 2 && version(torn) == LibraryUpgrade.current)
        check("up.damagedShow.told", r.unreadNotes.contains { $0.contains("show.json is damaged") && $0.contains(aside.keys.first ?? "?") })
    }

    private static func dropped(_ check: (String, Bool) -> Void) {
        func make() -> URL {
            let root = library(version: LibraryUpgrade.current) { $0["macros"] = ($0["macros"] as? [Any] ?? []) + [42]; $0["logo"] = ["kind": "image"] }
            var p = object(file(root, "Presentations/Test Song.json"))
            p["groups"] = (p["groups"] as? [Any] ?? []) + ["not a group"]
            try? json(p).write(to: root.appendingPathComponent("Presentations/Test Song.json"))
            return root
        }
        let root = make(); defer { try? fm.removeItem(at: root) }
        let before = data(root)
        let s = Store(root: root)
        let note = s.unreadNotes.joined()
        check("up.dropped.told", note.contains("macros 2") && note.contains("logo") && note.contains("In Test Song, 1 entry") && note.contains("groups 2"))
        check("up.dropped.restLoaded", isWhole(s))
        check("up.dropped.fileWaits", file(root, "Presentations/Test Song.json") == before["Presentations/Test Song.json"])
        if var p = s.presentation(songID) { p.key = "D"; s.update(p) }
        s.saveNow()
        let kept = Backups.list(in: root).map { file($0.folder, "Presentations/Test Song.json") }
        check("up.dropped.keptBeforeSave", kept.contains(before["Presentations/Test Song.json"]) && s.unreadNotes.count == 2)
        check("up.dropped.saved", object(file(root, "Presentations/Test Song.json"))["key"] as? String == "D")
        let n = Backups.list(in: root).count
        s.editShow { $0.playlists.append(Playlist(name: "Later")) }; s.saveNow()
        check("up.dropped.onlyOnce", Backups.list(in: root).count == n && Store(root: root).unreadNotes.isEmpty)

        // No backup, no saving over it. What has nothing to lose still saves.
        let full = make(); defer { try? fm.removeItem(at: full) }
        try? Data([1]).write(to: full.appendingPathComponent("Backups"))
        let fullBefore = data(full)
        let f = Store(root: full)
        if var p = f.presentation(songID) { p.key = "D"; f.update(p) }
        f.update(Presentation(name: "Added Song"))
        f.editShow { $0.playlists.append(Playlist(name: "Later")) }
        f.saveNow()
        check("up.dropped.noBackupNoSave", file(full, "show.json") == fullBefore["show.json"]
              && file(full, "Presentations/Test Song.json") == fullBefore["Presentations/Test Song.json"] && !f.problems.isEmpty)
        check("up.dropped.othersSave", file(full, "Presentations/Added Song.json") != nil)
        try? fm.removeItem(at: full.appendingPathComponent("Backups"))
        f.saveNow()
        check("up.dropped.savesOnceBackedUp", object(file(full, "Presentations/Test Song.json"))["key"] as? String == "D"
              && Backups.list(in: full).contains { file($0.folder, "show.json") == fullBefore["show.json"] })
    }

    private static func backups(_ check: (String, Bool) -> Void) {
        let store = Store.shared
        store.saveNow()
        /// A backup in the test library's own Backups: the library as it is with the fixture's things added, so
        /// restoring it deletes nothing.
        func entry(_ stamp: String, _ version: Int?) -> Backups.Entry {
            let src = library(); defer { try? fm.removeItem(at: src) }
            let to = Backups.shared.folder.appendingPathComponent(stamp)
            try? fm.createDirectory(at: to, withIntermediateDirectories: true)
            try? fm.copyItem(at: store.root.appendingPathComponent("Presentations"), to: to.appendingPathComponent("Presentations"))
            for f in ["Test Song.json", "Test Notice.json"] { try? file(src, "Presentations/" + f)?.write(to: to.appendingPathComponent("Presentations/" + f)) }
            var o = object(file(store.root, "show.json"))
            o["macros"] = object(file(src, "show.json"))["macros"]
            o[LibraryUpgrade.versionKey] = version
            try? json(o).write(to: to.appendingPathComponent("show.json"))
            return Backups.Entry(folder: to, date: Date(), presentations: 2, note: "")
        }
        let macros = store.show.macros
        let old = entry("2001-01-01 01.01.01", nil), new = entry("2001-01-01 01.01.02", LibraryUpgrade.current + 1)
        defer { for e in [old, new] { try? fm.removeItem(at: e.folder) } }

        // The steps run on an old backup, and the backup itself stays as it was.
        let oldBefore = contents(old.folder)
        let read = try? Backups.read(old, steps: rename)
        check("up.restore.old.steps", read?.snapshot.show.macros.first?.name == "Renamed 1 2"
              && read?.snapshot.presentations.first { $0.id == songID }?.name == "Test Song (2)" && read?.unread.isEmpty == true)
        let live = data(store.root), count = store.presentations.count
        // One from a newer version is refused with the reason, and nothing changes.
        var why = ""
        do { try Backups.shared.restore(new) } catch { why = error.localizedDescription }
        check("up.restore.newer.refused", why.contains("newer version") && store.presentations.count == count && data(store.root) == live)
        do {
            try Backups.shared.restore(old)
            check("up.restore.old", store.presentation(songID)?.groups.first?.slides.count == 2 && store.presentation(noticeID) != nil && store.show.macros.map(\.name) == ["Fixture Macro"])
        } catch { check("up.restore.old", false) }
        check("up.restore.old.backupKept", contents(old.folder) == oldBefore)
        store.undo()
        check("up.restore.old.undo", store.presentations.count == count && store.presentation(songID) == nil && store.show.macros == macros)

        // Daily backups never push out the ones from before an upgrade, which have a limit of their own.
        func made(_ n: Int, _ note: String, _ age: Int) -> [Backups.Entry] {
            (0..<n).map { i in Backups.Entry(folder: URL(fileURLWithPath: "/\(note) \(i)"), date: Date(timeIntervalSince1970: Double(-age - i)), presentations: 0, note: note) }
        }
        let original = Backups.originalNote + "the upgrade"
        check("up.prune.keepsOriginals", Backups.expired(made(40, "daily", 0) + made(3, original, 1000)).allSatisfy { $0.note == "daily" }
              && Backups.expired(made(40, "daily", 0) + made(3, original, 1000)).count == 10)
        check("up.prune.bounded", Backups.expired(made(Backups.keepOriginals + 2, original, 0)).count == 2)
    }

    private static func bundles(_ check: (String, Bool) -> Void) {
        let store = Store.shared
        // Older: the same steps, on its own lists and presentations.
        let raw = json(["version": 2, "macros": [["id": UUID().uuidString, "name": "m"]], "presentations": [["id": songID.uuidString, "name": "Test Song"], 42]])
        let up = object(try? LibraryUpgrade.upgradedBundle(raw, steps: rename))
        check("up.bundle.steps", (up["macros"] as? [[String: Any]])?.first?["name"] as? String == "Renamed 1 2"
              && ((up["presentations"] as? [Any])?.first as? [String: Any])?["name"] as? String == "Test Song (2)"
              && (up["presentations"] as? [Any])?.count == 2 && up["schemaVersion"] as? Int == 2)

        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cs-upgrade-bundle-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: dir) }
        func bundle(_ name: String, _ version: Int?) -> URL {
            let folder = dir.appendingPathComponent(name), file = dir.appendingPathComponent(name + ".cuescreens")
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            var o: [String: Any] = ["version": 2, "presentations": [["id": UUID().uuidString, "name": "Bundle \(name)", "groups": []], "not one"]]
            o["schemaVersion"] = version
            try? json(o).write(to: folder.appendingPathComponent("cuescreens.json"))
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto"); p.arguments = ["-c", "-k", folder.path, file.path]
            try? p.run(); p.waitUntilExit()
            return file
        }
        let r = try? LibraryBundle.importFile(bundle("Old", nil))
        check("up.bundle.old", r?.added == ["Bundle Old"] && r?.notes.contains { $0.contains("1 entry") } == true)
        var why = ""
        do { _ = try LibraryBundle.importFile(bundle("New", LibraryUpgrade.current + 1)) } catch { why = error.localizedDescription }
        check("up.bundle.newer.refused", why.contains("newer version") && !store.presentations.contains { $0.name == "Bundle New" })
        if let p = store.presentations.first(where: { $0.name == "Bundle Old" }) { store.delete(p.id) }
    }
}
#endif
