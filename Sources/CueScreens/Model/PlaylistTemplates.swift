import CryptoKit
import Foundation

/// Playlists kept as templates: the church's usual service (the welcome, announcements, a Worship section,
/// the message, the response) that a new service starts from, so only the songs change from week to week.
///
/// A playlist is a template when it is marked as one, or when it is named "Template" (the name Director's
/// services already start from). One template can be the default: "New playlist" starts from it, and so do a
/// Planning Center import and a Director setlist. The songs of an import go in the template's Worship section.
@MainActor
enum PlaylistTemplates {
    static var store: Store { Store.shared }
    /// The header the songs go under.
    static let worship = ServiceSync.header
    static let worshipColor = RGBA(hex: "#2F5D9C")

    nonisolated static func isTemplate(_ pl: Playlist) -> Bool {
        pl.isTemplate == true || pl.name.caseInsensitiveCompare("Template") == .orderedSame
    }

    static var all: [Playlist] { store.show.playlists.filter(isTemplate) }

    /// The template new playlists start from, when one is chosen and still there.
    static var defaultTemplate: Playlist? {
        store.show.defaultPlaylistTemplateID.flatMap { store.playlist($0) }
    }

    /// A template by id or name: "" or nil is the default, "none" is none.
    static func find(_ ref: String?) throws -> Playlist? {
        let s = (ref ?? "").trimmingCharacters(in: .whitespaces)
        if s.isEmpty { return defaultTemplate }
        if s.caseInsensitiveCompare("none") == .orderedSame { return nil }
        let pls = store.show.playlists
        if let id = UUID(uuidString: s), let pl = pls.first(where: { $0.id == id }) { return pl }
        if let pl = pls.first(where: { $0.name.caseInsensitiveCompare(s) == .orderedSame }) { return pl }
        let names = all.map(\.name)
        throw PlanningCenter.Problem(message: "No template called \(s)." + (names.isEmpty ? " There are no templates yet." : " The templates are: \(names.joined(separator: ", "))."))
    }

    /// Marks a playlist as a template, or takes the mark off. Taking it off also stops it being the default.
    static func setTemplate(_ id: UUID, _ on: Bool) {
        store.editShow { s in
            guard let i = s.playlists.firstIndex(where: { $0.id == id }) else { return }
            if on { mark(&s.playlists[i]) } else { s.playlists[i].isTemplate = nil }
            if !on, s.defaultPlaylistTemplateID == id { s.defaultPlaylistTemplateID = nil }
        }
    }

    /// Makes a playlist the default template (marking it a template), or clears the default with nil.
    static func setDefault(_ id: UUID?) {
        store.editShow { s in
            s.defaultPlaylistTemplateID = id
            if let id, let i = s.playlists.firstIndex(where: { $0.id == id }) {
                mark(&s.playlists[i])
            }
        }
    }

    /// A template is never the upcoming service, and no import or Director setlist writes to it.
    private static func mark(_ pl: inout Playlist) {
        pl.isTemplate = true
        pl.date = nil
        pl.planningCenterPlanID = nil
        pl.planningCenterItems = nil
        pl.planningCenterState = nil
        pl.directorSetlistID = nil
    }

    /// Chooses the header a playlist's songs go under. False when it has no such header.
    @discardableResult static func setSongsSection(_ id: UUID, _ title: String) -> Bool {
        guard let h = store.playlist(id)?.items.first(where: { isHeader($0, title) }) else { return false }
        store.editShow { s in if let i = s.playlists.firstIndex(where: { $0.id == id }) { s.playlists[i].songsSection = Self.title(h) } }
        return true
    }

    /// Renames a header, and keeps the songs going under it when it is the one they go under.
    static func renameHeader(_ item: UUID, to name: String, in pl: inout Playlist) {
        guard let i = pl.items.firstIndex(where: { $0.id == item }) else { return }
        let under = songsSection(of: pl)
        let isSongs = under.map { u in pl.items.firstIndex { isHeader($0, u) } == i } ?? false
        pl.items[i].kind = .header(name)
        if isSongs { pl.songsSection = name }
    }

    /// An item's name as the playlist shows it.
    static func title(_ i: PlaylistItem) -> String {
        switch i.kind {
        case .header(let t), .placeholder(let t): t
        case .presentation(let id): i.label ?? store.presentation(id)?.name ?? "Missing presentation"
        case .media(let m): m.name
        }
    }

    // MARK: Choosing what a template keeps

    /// The operator's choices in the template sheet, saved by `save`.
    @MainActor struct Draft {
        var source: Playlist
        /// True for a new template, saved as a copy so the service it comes from stays; false for changing a template.
        var isNew: Bool
        var name: String
        var keep: Set<UUID>
        /// The header item the songs go under; nil gives them a new Worship header at the end.
        var songsUnder: UUID?
        var makeDefault: Bool

        struct Section: Identifiable { var header: PlaylistItem?; var items: [PlaylistItem]; var id: UUID }

        /// The playlist as the sheet lists it: each header with what is under it, and first what comes before any header.
        var sections: [Section] {
            var out: [Section] = []
            for i in source.items {
                if i.isHeader { out.append(Section(header: i, items: [], id: i.id)) }
                else if out.isEmpty { out.append(Section(header: nil, items: [i], id: i.id)) }
                else { out[out.count - 1].items.append(i) }
            }
            return out
        }

        private func under(_ header: UUID) -> [PlaylistItem] { sections.first { $0.header?.id == header }?.items ?? [] }

        /// Ticks a header with everything under it, or unticks them all. The songs' header stays, and its songs are
        /// not ticked with it: they change every week.
        mutating func setHeader(_ id: UUID, _ on: Bool) {
            if !on, id == songsUnder { return }
            let all = under(id).filter { !(on && id == songsUnder && PlaylistTemplates.isSong($0)) }.map(\.id) + [id]
            if on { keep.formUnion(all) } else { keep.subtract(all) }
        }

        /// Ticks one item, with its header so it doesn't land under another one.
        mutating func setItem(_ id: UUID, _ on: Bool) {
            guard on else { keep.remove(id); return }
            keep.insert(id)
            if let h = sections.first(where: { $0.items.contains { $0.id == id } })?.header { keep.insert(h.id) }
        }

        mutating func setSongsUnder(_ id: UUID) {
            songsUnder = id
            keep.insert(id)
            keep.subtract(under(id).filter(PlaylistTemplates.isSong).map(\.id))
        }

        /// Songs go under a header by its title, so of two with the same title only the first can take them.
        func canTakeSongs(_ id: UUID) -> Bool {
            guard let h = source.items.first(where: { $0.id == id }) else { return false }
            let t = PlaylistTemplates.title(h)
            return source.items.first { PlaylistTemplates.isHeader($0, t) }?.id == id
        }
    }

    static func isSong(_ i: PlaylistItem) -> Bool {
        if case .presentation(let id) = i.kind { return store.presentation(id)?.kind == .song }
        return false
    }

    /// The choices to start from: everything but the songs in the songs' section, or a template as it is.
    static func draft(_ pl: Playlist, makeDefault: Bool = false) -> Draft {
        let isNew = !isTemplate(pl)
        let under = songsSection(of: pl).flatMap { t in pl.items.first { isHeader($0, t) }?.id }
        // "Sunday Morning · 20 December 2026", as an import names it, is for every week without its date.
        let base = pl.name.components(separatedBy: " · ").first ?? pl.name
        let name = isNew ? LibraryBundle.unique("\(base) template", taken: Set(store.show.playlists.map { $0.name.lowercased() })) : pl.name
        var d = Draft(source: pl, isNew: isNew, name: name, keep: Set(pl.items.map(\.id)), songsUnder: nil,
                      makeDefault: makeDefault || store.show.defaultPlaylistTemplateID == pl.id)
        if let under { if isNew { d.setSongsUnder(under) } else { d.songsUnder = under } }
        // What an import placed (the songs, and a line between two of them) is that week's.
        if isNew { d.keep.subtract(Set(pl.planningCenterItems ?? []).subtracting([under].compactMap { $0 })) }
        return d
    }

    /// Saves the sheet's choices: a new template, or the template changed in place. Returns its id.
    @discardableResult static func save(_ d: Draft) -> UUID {
        var pl = isTemplate(d.source) ? (store.playlist(d.source.id) ?? d.source) : Playlist(name: d.name)
        let name = d.name.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty { pl.name = name }
        pl.items = d.source.items.filter { d.keep.contains($0.id) }
        if let h = d.source.items.first(where: { $0.id == d.songsUnder }) {
            pl.songsSection = title(h)
        } else {
            pl.items.append(PlaylistItem(kind: .header(worship), color: worshipColor))
            pl.songsSection = worship
        }
        if d.isNew { pl.items = pl.items.map { var i = $0; i.id = UUID(); return i } }
        mark(&pl)
        let made = pl
        store.editShow { s in
            if let i = s.playlists.firstIndex(where: { $0.id == made.id }) { s.playlists[i] = made } else { s.playlists.append(made) }
            if d.makeDefault { s.defaultPlaylistTemplateID = made.id }
            else if s.defaultPlaylistTemplateID == made.id { s.defaultPlaylistTemplateID = nil }
        }
        return made.id
    }

    /// When a new service from a template is held: the next service time, else today.
    static var nextServiceDate: Date {
        ServiceTime.next(after: Date(), in: store.show.serviceTimes) ?? Date()
    }

    /// A copy of the template's items, each with an id of its own.
    static func items(of t: Playlist) -> [PlaylistItem] {
        t.items.map { var i = $0; i.id = UUID(); return i }
    }

    /// The header a playlist's songs go under: the one it was made with, else "Worship", else the header most of its
    /// songs are under now. nil when it has none, so filling adds a Worship section.
    static func songsSection(of pl: Playlist) -> String? {
        if let s = pl.songsSection, pl.items.contains(where: { isHeader($0, s) }) { return s }
        if pl.items.contains(where: { isHeader($0, worship) }) { return worship }
        var under: String?, counts: [(title: String, songs: Int)] = []
        for i in pl.items {
            if case .header(let t) = i.kind { under = t; counts.append((t, 0)) }
            else if case .presentation(let id) = i.kind, under != nil, store.presentation(id)?.kind == .song { counts[counts.count - 1].songs += 1 }
        }
        // The first of equals: the set usually opens the service.
        return counts.filter { $0.songs > 0 }.reduce(nil as (title: String, songs: Int)?) { best, c in (best?.songs ?? 0) >= c.songs ? best : c }?.title
    }

    static func isHeader(_ i: PlaylistItem, _ title: String) -> Bool {
        if case .header(let t) = i.kind { return PlanningCenter.titleKey(t) == PlanningCenter.titleKey(title) }
        return false
    }

    /// `items` with `songs` in the songs' section in place of what it held (up to the next header), and nowhere else
    /// in the list. Items with no such section get a Worship one at the end.
    static func fillWorship(_ items: [PlaylistItem], with songs: [PlaylistItem], section: String? = nil) -> [PlaylistItem] {
        guard let h = items.firstIndex(where: { isHeader($0, section ?? worship) }) else {
            return items + [PlaylistItem(kind: .header(worship), color: worshipColor)] + songs
        }
        let end = items[(h + 1)...].firstIndex { if case .header = $0.kind { return true }; return false } ?? items.count
        let placed = Set(songs.map(\.kind))
        func others(_ part: ArraySlice<PlaylistItem>) -> [PlaylistItem] { part.filter { !placed.contains($0.kind) } }
        return others(items[..<h]) + [items[h]] + songs + others(items[end...])
    }

    // MARK: Importing a plan again

    /// What an operator can change in a playlist, in short: its name, date and items, and the order each song is
    /// sung in. Kept by an import, so the next one can tell an edited playlist from one it can update.
    static func state(_ pl: Playlist) -> String {
        struct Part: Encodable { var item: PlaylistItem; var sung: [UUID]? }
        struct All: Encodable { var name: String; var date: Int?; var parts: [Part] }
        let parts = pl.items.map { i -> Part in
            guard case .presentation(let id) = i.kind, let a = i.arrangementID else { return Part(item: i, sung: nil) }
            return Part(item: i, sung: store.presentation(id)?.arrangements.first { $0.id == a }?.groupIDs)
        }
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        let data = (try? e.encode(All(name: pl.name, date: pl.date.map { Int($0.timeIntervalSince1970) }, parts: parts))) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Changed since its import, or not known to be unchanged (imported before this was kept, or made by hand).
    static func isEdited(_ pl: Playlist) -> Bool { pl.planningCenterState != state(pl) }

    /// `name`, or "name (2)" and so on when another playlist has it.
    static func freeName(_ name: String, besides id: UUID? = nil) -> String {
        let taken = Set(store.show.playlists.filter { $0.id != id }.map { $0.name.lowercased() })
        var n = 2, out = name
        while taken.contains(out.lowercased()) { out = "\(name) (\(n))"; n += 1 }
        return out
    }

    // MARK: Placing a plan's songs

    /// One line of a Planning Center plan, in the plan's order.
    struct PlanLine {
        enum Kind { case header, item, song }
        var title: String
        var kind: Kind
        /// What it is in a playlist: a song's slides, or a header for another line.
        var item: PlaylistItem
    }

    struct Placed {
        var items: [PlaylistItem]
        /// The items that came from the plan.
        var placed: [UUID] = []
        /// Where a song that isn't in the songs' section went, for the operator.
        var notes: [String] = []
    }

    /// `items` with the plan's songs where the plan has them. The plan's main set (its section named like the songs'
    /// section, else the one with the most songs) goes in the songs' section, in place of what that held. A song
    /// after the set follows the last line of the plan that is in the playlist too, so one sung after the message
    /// goes under Message; with no such line it joins the set. A line between two songs that stay together comes
    /// with them. Everything else in the playlist stays.
    ///
    /// `earlier` is what the last import of this plan placed. It is taken out first, except a header the operator
    /// has put something under.
    static func place(_ plan: [PlanLine], in items: [PlaylistItem], section: String?, earlier: Set<UUID> = []) -> Placed {
        let songs = Set(plan.filter { $0.kind == .song }.map(\.item.kind))
        var out: [PlaylistItem] = [], followed: [PlaylistItemKind: UUID] = [:]
        for (n, i) in items.enumerated() {
            let fromPlan = earlier.contains(i.id) || songs.contains(i.kind)
            let empty = !i.isHeader || items[(n + 1)...].prefix { !$0.isHeader }.allSatisfy { earlier.contains($0.id) || songs.contains($0.kind) }
            if fromPlan && empty { followed[i.kind] = out.last?.id } else { out.append(i) }
        }
        func sectionEnd(_ h: Int) -> Int { out[(h + 1)...].firstIndex(where: \.isHeader) ?? out.count }
        if !out.contains(where: { isHeader($0, section ?? worship) }) { out.append(PlaylistItem(kind: .header(worship), color: worshipColor)) }
        let h = out.firstIndex { isHeader($0, section ?? worship) } ?? out.count - 1
        let set = out[h].id
        out.removeSubrange((h + 1)..<sectionEnd(h))

        // The plan's main set: where it starts, and its header when it has one.
        var parts: [(start: Int, title: String?, songs: Int)] = [(0, nil, 0)]
        for (n, l) in plan.enumerated() {
            if l.kind == .header { parts.append((n, l.title, 0)) } else if l.kind == .song { parts[parts.count - 1].songs += 1 }
        }
        let named = parts.first { p in p.songs > 0 && p.title.map { PlanningCenter.titleKey($0) == PlanningCenter.titleKey(title(out[h])) } == true }
        let most = parts.map(\.songs).max() ?? 0
        let main = (named ?? parts.first { $0.songs == most })!

        // The playlist's own line for a line of the plan: after the songs' section for what follows the set, before it otherwise.
        func line(_ title: String, afterSet: Bool) -> UUID? {
            let key = PlanningCenter.titleKey(title)
            guard !key.isEmpty else { return nil }
            func same(_ i: PlaylistItem) -> Bool { !isSong(i) && PlanningCenter.titleKey(Self.title(i)) == key }
            return afterSet ? out[(h + 1)...].first(where: same)?.id : out[..<h].last(where: same)?.id
        }
        var under = set, inRun = false, between: [PlanLine] = [], unknown: String?
        var going: [(under: UUID, item: PlaylistItem)] = [], notes: [String] = []
        for (n, l) in plan.enumerated() {
            if n == main.start { under = set; inRun = false; between = []; unknown = nil }
            if n == main.start, l.kind == .header { continue }
            if l.kind == .song {
                if inRun { going += between.map { (under, $0.item) } }
                going.append((under, l.item))
                if under != set, let at = out.first(where: { $0.id == under }) { notes.append("\(l.title) is under \(title(at)), as in the plan.") }
                else if let unknown { notes.append("\(l.title) comes under \(unknown) in the plan, which this playlist doesn't have, so it is with the other songs.") }
                inRun = true; between = []
            } else if let at = line(l.title, afterSet: n >= main.start) {
                under = at; inRun = false; between = []
            } else if l.kind == .header {
                inRun = false; between = []
                if under == set { unknown = l.title }
            } else if !l.title.isEmpty {
                between.append(l)
            }
        }

        var last: [UUID: UUID] = [:]
        for g in going {
            guard let a = out.firstIndex(where: { $0.id == g.under }) else { continue }
            var at = a + 1
            if let l = last[g.under].flatMap({ id in out.firstIndex { $0.id == id } }) {
                at = l + 1
            } else if g.under != set, out[a].isHeader {
                at = sectionEnd(a)
                // It keeps its place among what the operator has there.
                if let f = followed[g.item.kind].flatMap({ id in out.firstIndex { $0.id == id } }), (a..<at).contains(f) { at = f + 1 }
            }
            out.insert(g.item, at: at)
            last[g.under] = g.item.id
        }
        return Placed(items: out, placed: going.map(\.item.id), notes: notes)
    }
}
