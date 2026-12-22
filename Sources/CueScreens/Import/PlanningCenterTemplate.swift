import Foundation

/// The church's usual service, read from its Planning Center plans: the headers and items that come back week after
/// week, in their usual order, and the one the songs sit under. Claude shows it to the operator, who chooses what
/// to import and whether to keep it as a playlist template (PlaylistTemplates).
@MainActor
extension PlanningCenter {
    /// One line of a plan, as the search needs it.
    struct Line { var title: String; var kind: String }      // kind: "header", "item" or "song"

    struct Usual {
        struct Entry { var title: String; var key: String; var kind: String; var plans: Int }
        var plans = 0                    // the plans with anything in them
        var usual: [Entry] = []          // in at least 60% of them, in service order
        var sometimes: [Entry] = []      // in at least two, but fewer than that
        var songsUnder: Entry?           // the usual entry most songs come after
        var songsPerPlan = 0
        /// Enough to call a template: three plans or more, with something in common.
        var found: Bool { plans >= 3 && !usual.isEmpty }
    }

    /// A title as it is compared from week to week: without its number ("4. Offering"), case, accents or punctuation.
    static func titleKey(_ s: String) -> String {
        let bare = s.replacingOccurrences(of: #"^\s*\d+\s*[.):-]\s*"#, with: "", options: .regularExpression)
        let k = ChordCharts.loose(bare).folding(options: .diacriticInsensitive, locale: nil)
        return k.isEmpty ? s.lowercased().trimmingCharacters(in: .whitespaces) : k
    }

    /// What the plans (newest first) have in common. A title used twice in one plan counts as two entries.
    static func usual(in plans: [[Line]]) -> Usual {
        let plans = plans.filter { !$0.isEmpty }
        var out = Usual(plans: plans.count)
        guard !plans.isEmpty else { return out }
        var seen: [String: (entry: Usual.Entry, place: Double)] = [:]
        var keyed: [[(key: String?, line: Line)]] = []
        for plan in plans {
            var times: [String: Int] = [:]
            var row: [(key: String?, line: Line)] = []
            let fixed = plan.filter { $0.kind != "song" && !$0.title.isEmpty }.count
            var n = 0
            for line in plan {
                guard line.kind != "song", !line.title.isEmpty else { row.append((nil, line)); continue }
                let base = titleKey(line.title)
                times[base, default: 0] += 1
                let key = times[base]! == 1 ? base : "\(base)#\(times[base]!)"
                // Where it falls among the plan's fixed lines, 0 to 1, so plans of different lengths compare.
                let place = fixed > 1 ? Double(n) / Double(fixed - 1) : 0
                n += 1
                if seen[key] == nil { seen[key] = (Usual.Entry(title: line.title, key: key, kind: line.kind, plans: 0), 0) }
                seen[key]!.entry.plans += 1
                seen[key]!.place += place
                row.append((key, line))
            }
            keyed.append(row)
        }
        let need = max(2, Int((Double(plans.count) * 0.6).rounded(.up)))
        let ordered = seen.values.sorted {
            let a = $0.place / Double($0.entry.plans), b = $1.place / Double($1.entry.plans)
            return a == b ? $0.entry.key < $1.entry.key : a < b
        }.map(\.entry)
        out.usual = ordered.filter { $0.plans >= need }
        out.sometimes = ordered.filter { $0.plans >= 2 && $0.plans < need }
        // The songs' place: the usual entry each one follows, by majority.
        let usualKeys = Set(out.usual.map(\.key))
        var votes: [String: Int] = [:]
        var songs = 0
        for row in keyed {
            var last: String?
            for (key, line) in row {
                if line.kind == "song" { songs += 1; if let last { votes[last, default: 0] += 1 } }
                else if let key, usualKeys.contains(key) { last = key }
            }
        }
        out.songsPerPlan = Int((Double(songs) / Double(plans.count)).rounded())
        out.songsUnder = out.usual.filter { votes[$0.key] != nil }.max { votes[$0.key]! < votes[$1.key]! }
        return out
    }

    /// The last eight plans held and the next four, those with anything in them.
    static func findUsual(_ type: ServiceType) async throws -> Usual {
        let recent = try await plans(type.id, past: true).prefix(8)
        let coming = try await plans(type.id).prefix(4)
        var lines: [[Line]] = []
        for p in coming.reversed() + recent { lines.append(try await planLines(type.id, p.id)) }
        return usual(in: lines)
    }

    static func planLines(_ type: String, _ plan: String) async throws -> [Line] {
        try await planRows(type, plan).items.map { r in
            let a = attrs(r)
            let k = a["item_type"] as? String ?? "item"
            return Line(title: (a["title"] as? String ?? "").trimmingCharacters(in: .whitespaces), kind: k == "song" || k == "header" ? k : "item")
        }
    }

    /// The items an operator picked, by title as find_template and the plan show them.
    static func picked(_ title: String, in titles: [String]) -> Bool {
        let k = titleKey(title)
        return titles.contains { titleKey($0) == k }
    }

    /// Keeps the usual service as a playlist template: every usual entry, or only `titles` (usual or sometimes). The
    /// header the songs go under (the one found, or `songsUnder`) is always kept. A template of the same name is updated in place.
    static func saveTemplate(serviceType: String?, name: String?, titles: [String]?, songsUnder: String? = nil, makeDefault: Bool?) async throws -> String {
        let type = try await PlanningCenter.serviceType(serviceType)
        var u = try await findUsual(type)
        guard u.found else { throw Problem(message: "\(type.name) has too few plans with something in common to make a template from (\(u.plans) read).") }
        if let songsUnder, !songsUnder.isEmpty {
            guard let e = (u.usual + u.sometimes).first(where: { titleKey($0.title) == titleKey(songsUnder) }) else {
                throw Problem(message: "No \(songsUnder) in \(type.name)'s plans for the songs to go under. There are: \((u.usual + u.sometimes).map(\.title).joined(separator: ", ")).")
            }
            u.songsUnder = e
        }
        // Both lists in service order: the sometimes entries go in only when picked.
        let base = titles.map { t in (u.usual + u.sometimes).filter { picked($0.title, in: t) || $0.key == u.songsUnder?.key } } ?? u.usual
        if let titles {
            let all = u.usual + u.sometimes
            let missing = titles.filter { t in !all.contains { titleKey($0.title) == titleKey(t) } }
            if !missing.isEmpty { throw Problem(message: "Not in \(type.name)'s plans: \(missing.joined(separator: ", ")). There are: \(all.map(\.title).joined(separator: ", ")).") }
        }
        let store = Store.shared
        var items = base.map { e -> PlaylistItem in
            if e.key == u.songsUnder?.key { return PlaylistItem(kind: .header(e.title), color: PlaylistTemplates.worshipColor) }
            return e.kind == "header" ? PlaylistItem(kind: .header(e.title)) : libraryItem(e.title)
        }
        if u.songsUnder == nil, u.songsPerPlan > 0 {      // the songs open the service
            items.insert(PlaylistItem(kind: .header(PlaylistTemplates.worship), color: PlaylistTemplates.worshipColor), at: 0)
        }
        let name = name.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 } ?? "\(type.name) template"
        let taken = store.show.playlists.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        if let taken, !PlaylistTemplates.isTemplate(taken) { throw Problem(message: "There is already a playlist called \(name) that isn't a template. Choose another name.") }
        var pl = taken ?? Playlist(name: name)
        pl.items = items
        pl.isTemplate = true
        pl.date = nil
        pl.songsSection = u.songsUnder?.title ?? PlaylistTemplates.worship
        let made = pl
        // With no default yet, this is it: otherwise the next import would have nothing to start from.
        let isDefault = makeDefault ?? (PlaylistTemplates.defaultTemplate == nil)
        store.editShow { s in
            if let i = s.playlists.firstIndex(where: { $0.id == made.id }) { s.playlists[i] = made } else { s.playlists.append(made) }
            if isDefault { s.defaultPlaylistTemplateID = made.id }
        }
        return "Saved the template \(name) with \(items.count) items" + (isDefault ? ", the default for new services" : "")
            + ". Songs go under \(made.songsSection ?? PlaylistTemplates.worship)."
    }

    /// What Claude shows the operator before importing: the usual service, what the plan holds, and what to ask.
    static func proposal(serviceType: String?, plan planID: String?) async throws -> String {
        let type = try await PlanningCenter.serviceType(serviceType)
        let u = try await findUsual(type)
        var out: [String] = []
        func row(_ e: Usual.Entry) -> String { "- \(e.title) (\(e.kind), \(e.plans) of \(u.plans) plans)" }
        if u.found {
            out.append("\(type.name) follows a usual service, found in \(u.plans) recent and coming plans:")
            out += u.usual.map { row($0) + ($0.key == u.songsUnder?.key ? "  <- the songs go here, about \(u.songsPerPlan) a week" : "") }
            if !u.sometimes.isEmpty { out.append("Only some weeks:"); out += u.sometimes.map(row) }
        } else {
            out.append("\(type.name) has no usual service to find yet (\(u.plans) plans with items read).")
        }
        let coming = try await plans(type.id)
        if let plan = planID?.isEmpty == false ? try await findPlan(type, planID) : coming.first {
            out.append("The plan to import, \(plan.dates) (id \(plan.id)):")
            out += try await planLines(type.id, plan.id).map { "- \($0.title) (\($0.kind))" }
        }
        let templates = PlaylistTemplates.all.map { $0.name + ($0.id == PlaylistTemplates.defaultTemplate?.id ? " (default)" : "") }
        out.append(templates.isEmpty ? "There are no templates in the app yet." : "Templates in the app: \(templates.joined(separator: ", ")).")
        out.append("""
            Nothing was imported or saved. Show the operator the usual service in a short list, in their language, and ask:
            1. What to bring from this plan: only the songs, the whole plan, or the songs and the items they name.
            2. \(u.found ? "Whether to keep this usual service as a template in the app, which lines to leave out or add, and whether the songs go under the header marked above or another one." : "Nothing about a template: there isn't one to keep.")
            Wait for the answer. Then save_template first if they want it, and import with songs_only or items as they chose.
            """)
        return out.joined(separator: "\n")
    }
}
