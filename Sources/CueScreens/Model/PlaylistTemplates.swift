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
            s.playlists[i].isTemplate = on ? true : nil
            if on { s.playlists[i].date = nil }      // a template is never the upcoming service
            if !on, s.defaultPlaylistTemplateID == id { s.defaultPlaylistTemplateID = nil }
        }
    }

    /// Makes a playlist the default template (marking it a template), or clears the default with nil.
    static func setDefault(_ id: UUID?) {
        store.editShow { s in
            s.defaultPlaylistTemplateID = id
            if let id, let i = s.playlists.firstIndex(where: { $0.id == id }) {
                s.playlists[i].isTemplate = true
                s.playlists[i].date = nil
            }
        }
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
}
