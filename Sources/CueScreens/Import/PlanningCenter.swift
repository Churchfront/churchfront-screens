import Foundation

/// Planning Center Services: the church's plan becomes the
/// playlist. Songs match the library (or are built from Planning Center's
/// lyrics and chord chart when the library lacks them), the plan's key becomes
/// the song's playing key, and the arrangement's sequence becomes its
/// arrangement. By default only the songs come over, into the Worship section
/// of the church's template (PlaylistTemplates); the whole plan, headers and
/// all, is a setting away.
///
/// Signs in with a Personal Access Token (an application ID and secret the
/// church makes at api.planningcenteronline.com), kept in the keychain.
@MainActor
enum PlanningCenter {
    static let appIDKey = "planningcenter.appid"
    static let secretKey = "planningcenter.secret"

    struct Problem: LocalizedError { var message: String; var errorDescription: String? { message } }

    static let liveBase = "https://api.planningcenteronline.com"

    /// Debug builds can point at the stand-in server (Tools/dev/pco_mock.py). A release build always talks to
    /// Planning Center itself, so nothing in the environment can send a church's credentials somewhere else.
    static var base: String {
        #if DEBUG
        return ProcessInfo.processInfo.environment["CUESCREENS_PCO_BASE"] ?? liveBase
        #else
        return liveBase
        #endif
    }

    /// The stand-in server's "id:secret", debug builds only. A release build reads only the keychain.
    static var testToken: [String]? {
        #if DEBUG
        return ProcessInfo.processInfo.environment["CUESCREENS_PCO_TOKEN"]?.split(separator: ":", maxSplits: 1).map(String.init)
        #else
        return nil
        #endif
    }
    static var signedIn: Bool { Keychain.get(appIDKey)?.isEmpty == false && Keychain.get(secretKey)?.isEmpty == false }

    static func save(appID: String, secret: String) {
        Keychain.set(appIDKey, appID.trimmingCharacters(in: .whitespacesAndNewlines))
        Keychain.set(secretKey, secret.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // MARK: HTTP

    static func get(_ path: String) async throws -> [String: Any] {
        // Debug tests pass a token for the stand-in server instead of touching the keychain.
        let testToken = Self.testToken
        guard let id = testToken?.first ?? Keychain.get(appIDKey), let secret = (testToken?.count == 2 ? testToken?.last : nil) ?? Keychain.get(secretKey),
              !id.isEmpty, !secret.isEmpty else {
            throw Problem(message: "Planning Center isn't connected. Add a Personal Access Token in Settings, General, Planning Center.")
        }
        guard let url = URL(string: path.hasPrefix("http") ? path : base + path) else { throw Problem(message: "Bad address \(path).") }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue("Basic " + Data("\(id):\(secret)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        req.setValue("Churchfront Screens", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw Problem(message: "Planning Center didn't accept the token. Check the application ID and secret.") }
        if code == 403 { throw Problem(message: "This Planning Center token can't see Services. Give it access to Services.") }
        guard (200..<300).contains(code), let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Problem(message: "Planning Center answered \(code).")
        }
        return obj
    }

    private static func rows(_ obj: [String: Any]) -> [[String: Any]] { obj["data"] as? [[String: Any]] ?? [] }
    static func attrs(_ r: [String: Any]) -> [String: Any] { r["attributes"] as? [String: Any] ?? [:] }
    private static func relID(_ r: [String: Any], _ name: String) -> String? {
        ((r["relationships"] as? [String: Any])?[name] as? [String: Any]).flatMap { ($0["data"] as? [String: Any])?["id"] as? String }
    }

    // MARK: Reading

    struct ServiceType { var id: String; var name: String }
    struct Plan { var id: String; var title: String; var dates: String; var date: Date? }

    static func serviceTypes() async throws -> [ServiceType] {
        rows(try await get("/services/v2/service_types?per_page=50")).map {
            ServiceType(id: $0["id"] as? String ?? "", name: attrs($0)["name"] as? String ?? "Service")
        }
    }

    /// The next plans, soonest first, or the ones already held, latest first.
    static func plans(_ serviceType: String, past: Bool = false) async throws -> [Plan] {
        let iso = ISO8601DateFormatter()
        return rows(try await get("/services/v2/service_types/\(serviceType)/plans?filter=\(past ? "past&order=-sort_date" : "future&order=sort_date")&per_page=10")).map {
            let a = attrs($0)
            return Plan(id: $0["id"] as? String ?? "", title: a["title"] as? String ?? "",
                        dates: a["dates"] as? String ?? "", date: (a["sort_date"] as? String).flatMap { iso.date(from: $0) })
        }
    }

    /// A plan by id, among the coming ones and those held lately, or the next one when no id is given. An id that
    /// isn't there is refused: importing another Sunday in its place would go unnoticed.
    static func findPlan(_ type: ServiceType, _ id: String?) async throws -> Plan {
        let coming = try await plans(type.id)
        guard let id, !id.isEmpty else {
            guard let next = coming.first else { throw Problem(message: "\(type.name) has no upcoming plans.") }
            return next
        }
        if let p = coming.first(where: { $0.id == id }) { return p }
        if let p = try await plans(type.id, past: true).first(where: { $0.id == id }) { return p }
        throw Problem(message: "\(type.name) has no plan with the id \(id) among its coming and recent plans. The plans action lists them.")
    }

    /// A service type by id or name, the first when none is given.
    static func serviceType(_ v: String?) async throws -> ServiceType {
        let all = try await serviceTypes()
        guard !all.isEmpty else { throw Problem(message: "This Planning Center account has no service types.") }
        guard let v, !v.isEmpty else { return all[0] }
        if let t = all.first(where: { $0.id == v || $0.name.caseInsensitiveCompare(v) == .orderedSame }) { return t }
        if let t = all.first(where: { $0.name.lowercased().contains(v.lowercased()) }) { return t }
        throw Problem(message: "No service type called \(v). There are: \(all.map(\.name).joined(separator: ", ")).")
    }

    // MARK: Importing

    /// A plan's items in service order, and the songs, arrangements and keys they point at ("Song/123").
    static func planRows(_ type: String, _ plan: String) async throws -> (items: [[String: Any]], included: [String: [String: Any]]) {
        let obj = try await get("/services/v2/service_types/\(type)/plans/\(plan)/items?include=song,arrangement,key&per_page=100")
        var included: [String: [String: Any]] = [:]
        for inc in obj["included"] as? [[String: Any]] ?? [] {
            if let t = inc["type"] as? String, let id = inc["id"] as? String { included["\(t)/\(id)"] = attrs(inc) }
        }
        return (rows(obj).sorted { (attrs($0)["sequence"] as? Int ?? 0) < (attrs($1)["sequence"] as? Int ?? 0) }, included)
    }

    /// The library's presentation of a title. The closest name wins: the title as written, then its letters with
    /// what is in brackets ("Song (Live)" is another version of "Song"), then without the accents, and only then
    /// without the brackets. At each step a song comes before anything else, and a name without brackets before one with.
    static func inLibrary(_ title: String, among all: [Presentation]) -> Presentation? {
        func letters(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        func bare(_ s: String) -> String { s.folding(options: .diacriticInsensitive, locale: nil) }
        let steps: [(String) -> String] = [{ $0.trimmingCharacters(in: .whitespaces).lowercased() }, letters, { bare(letters($0)) },
                                           ChordCharts.loose, { bare(ChordCharts.loose($0)) }]
        for key in steps {
            let want = key(title)
            guard !want.isEmpty else { continue }
            let found = all.filter { key($0.name) == want }
            let songs = found.filter { $0.kind == .song }
            let from = songs.isEmpty ? found : songs
            if let p = from.first(where: { letters($0.name) == ChordCharts.loose($0.name) }) ?? from.first { return p }
        }
        return nil
    }

    /// An item that isn't a song: the library's presentation of that name when there is one, else a header.
    static func libraryItem(_ title: String) -> PlaylistItem {
        if let p = inLibrary(title, among: Store.shared.presentations) { return PlaylistItem(kind: .presentation(p.id)) }
        return PlaylistItem(kind: .header(title))
    }

    struct Result { var playlist: String; var lines: [String] }

    /// The plan (by id, or the next one) as a playlist.
    ///
    /// Songs only (the default, Settings): the plan's songs go in the songs' section of the template (by id or
    /// name, the default template when nil, none for "none"), and the rest of the service comes from the template.
    /// A song the plan has later, after the message say, goes there (PlaylistTemplates.place).
    /// Otherwise the whole plan is the playlist: headers, songs, and the other items as the library's copy or a
    /// header.
    ///
    /// A playlist already made from this plan is updated in place while nobody has changed it, so pulling again
    /// after the worship leader edits the plan keeps one copy. Once someone has, it stays as it is and the import
    /// makes a new playlist beside it. `update` puts the plan's songs in the edited one instead: with songs only,
    /// what the operator added around them stays.
    static func importPlan(serviceType: String?, plan planID: String?, songsOnly: Bool? = nil, template: String? = nil, items titles: [String]? = nil,
                           update: Bool = false) async throws -> Result {
        let songsOnly = titles != nil ? false : songsOnly ?? Store.shared.show.planningCenterSongsOnly
        let base = songsOnly ? try PlaylistTemplates.find(template) : nil
        let type = try await PlanningCenter.serviceType(serviceType)
        let plan = try await findPlan(type, planID)
        let (items, included) = try await planRows(type.id, plan.id)
        if let titles {
            let there = items.map { attrs($0)["title"] as? String ?? "" }
            let missing = titles.filter { !picked($0, in: there) }
            if !missing.isEmpty { throw Problem(message: "Not in this plan: \(missing.joined(separator: ", ")). Nothing was imported.") }
        }

        let store = Store.shared
        let name = type.name + " · " + (plan.dates.isEmpty ? plan.title : plan.dates)
        // The last one made from this plan. One of that name that isn't known to be from it counts as edited.
        let mine = store.show.playlists.filter { !PlaylistTemplates.isTemplate($0) && $0.planningCenterPlanID == plan.id }
        let named = store.show.playlists.last { !PlaylistTemplates.isTemplate($0) && $0.planningCenterPlanID == nil && $0.name == name }
        let existing = update ? mine.last ?? named : mine.last { !PlaylistTemplates.isEdited($0) }
        let wasEdited = existing.map(PlaylistTemplates.isEdited) ?? false
        let left = existing == nil ? mine.last ?? named : nil
        // The order a song is sung in stays as it is for every other playlist that has it.
        let keep = Set(store.show.playlists.filter { $0.id != existing?.id }.flatMap(\.items).compactMap(\.arrangementID))
        var planItems: [PlaylistItem] = []
        var planLines: [PlaylistTemplates.PlanLine] = []      // songs only: every line, to place the songs by
        var lines: [String] = []
        for item in items {
            let a = attrs(item)
            let title = (a["title"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            switch a["item_type"] as? String ?? "item" {
            case "song":
                let song = relID(item, "song").flatMap { included["Song/\($0)"] } ?? [:]
                let arr = relID(item, "arrangement").flatMap { included["Arrangement/\($0)"] } ?? [:]
                let key = relID(item, "key").flatMap { included["Key/\($0)"] } ?? [:]
                let songName = (song["title"] as? String) ?? title
                let (p, how) = songPresentation(name: songName, song: song, arrangement: arr,
                                                key: (key["name"] as? String) ?? (key["starting_key"] as? String) ?? (a["key_name"] as? String), keep: keep)
                if let p {
                    var it = PlaylistItem(kind: .presentation(p.id))
                    it.arrangementID = p.arrangementID
                    planItems.append(it)
                    planLines.append(.init(title: songName, kind: .song, item: it))
                } else if songsOnly {
                    // Its place in the set shows, so the gap is seen before the service.
                    planLines.append(.init(title: songName, kind: .song, item: PlaylistItem(kind: .placeholder(songName))))
                }
                lines.append("\(songName): \(how)")
            case let kind where songsOnly:
                planLines.append(.init(title: title, kind: kind == "header" ? .header : .item, item: libraryItem(title)))
            case _ where titles.map { !picked(title, in: $0) } ?? false:
                continue
            case "header":
                planItems.append(PlaylistItem(kind: .header(title)))
            default:
                // Announcements, the message, the offering: the library's copy when there is one.
                if !title.isEmpty { planItems.append(libraryItem(title)) }
            }
        }

        var pl = existing ?? Playlist(name: name)
        // An edited one keeps the name it was given.
        if !wasEdited { pl.name = PlaylistTemplates.freeName(name, besides: existing?.id) }
        pl.date = plan.date
        pl.planningCenterPlanID = plan.id
        // An explicitly named template starts an unchanged service over; otherwise a service already here keeps its shape.
        let startOver = songsOnly && template?.isEmpty == false && base != nil && !wasEdited
        if !songsOnly {
            pl.items = planItems
            pl.songsSection = nil
            pl.planningCenterItems = nil
        } else if let existing, !startOver, let section = PlaylistTemplates.songsSection(of: existing) {
            let p = PlaylistTemplates.place(planLines, in: existing.items, section: section, earlier: Set(existing.planningCenterItems ?? []))
            pl.items = p.items
            pl.planningCenterItems = p.placed
            pl.songsSection = section
            lines += ["Updated the songs under \(section); the rest of the playlist is as it was."] + p.notes
        } else {
            let section = base.flatMap(PlaylistTemplates.songsSection)
            let p = PlaylistTemplates.place(planLines, in: base.map(PlaylistTemplates.items) ?? [], section: section)
            pl.items = p.items
            pl.planningCenterItems = p.placed
            pl.songsSection = section
            lines.append(base.map { "Started from the template \($0.name); the songs are under \(section ?? PlaylistTemplates.worship)." }
                         ?? "No template: the playlist holds the songs only.")
            lines += p.notes
        }
        // One that was edited still is: the next import leaves it alone too.
        pl.planningCenterState = wasEdited ? nil : PlaylistTemplates.state(pl)
        if let left { lines.append("\(left.name) was changed since it was imported, so it stays as it is and this is a new playlist. To put the plan's songs in that one instead, import with update true.") }
        let made = pl
        store.editShow { s in
            if let i = s.playlists.firstIndex(where: { $0.id == made.id }) { s.playlists[i] = made } else { s.playlists.append(made) }
        }
        UIState.shared.playlistID = made.id
        return Result(playlist: made.name, lines: lines)
    }

    /// The library's copy of a song, or one built from Planning Center's
    /// lyrics. Either way the plan's key and the arrangement's order apply.
    private static func songPresentation(name: String, song: [String: Any], arrangement: [String: Any], key: String?, keep: Set<UUID>) -> (Presentation?, String) {
        let store = Store.shared
        var notes: [String] = []
        var p: Presentation
        if let found = inLibrary(name, among: store.presentations) {
            p = found
            notes.append("in the library")
        } else if let lyrics = arrangement["lyrics"] as? String, !lyrics.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            p = Presentation(name: name, kind: .song)
            p.groups = LyricParser.parse(lyrics)
            p.themeID = nil   // follows its type's theme
            if let author = song["author"] as? String { p.ccli.author = author }
            p.ccli.songNumber = ServiceSync.ccli(song["ccli_number"]) ?? ""      // null for a song without one
            notes.append("built from Planning Center's lyrics")
        } else {
            return (nil, "not in the library, and Planning Center has no lyrics for it")
        }
        // Chords: Planning Center's chart, when the song has none yet.
        if !p.groups.contains(where: { $0.slides.contains { $0.chords != nil } }),
           let chart = arrangement["chord_chart"] as? String, chart.contains("[") {
            var c = ChordChart.parse(chart)
            if c.key == nil { c.key = arrangement["chord_chart_key"] as? String }
            let r = ChordChart.attach(c, to: p)
            if r.matched > 0 { p = r.presentation; notes.append("chords on \(r.matched) of \(r.total) lines") }
        }
        if let k = key?.trimmingCharacters(in: .whitespaces), !k.isEmpty, Transpose.pitch(k.replacingOccurrences(of: "m", with: "")) != nil {
            p.playKey = k
            notes.append("plays in \(k)")
        }
        // The arrangement's sequence: ["Verse 1", "Chorus", "Verse 2", "Chorus"].
        if let seq = arrangement["sequence"] as? [String], !seq.isEmpty {
            let ids = seq.compactMap { s in
                p.groups.first { $0.name.caseInsensitiveCompare(s) == .orderedSame }?.id
                    ?? p.groups.first { ChordCharts.loose($0.name) == ChordCharts.loose(s) }?.id
            }
            if ids.count >= max(1, seq.count / 2) {
                let arrName = (arrangement["name"] as? String) ?? "Planning Center"
                // One sung in another playlist is never changed: a different order comes beside it, "Name 2".
                let mine = p.arrangements.filter { $0.name == arrName || $0.name.range(of: "^\(NSRegularExpression.escapedPattern(for: arrName)) \\d+$", options: .regularExpression) != nil }
                let a: Arrangement
                if let same = mine.first(where: { $0.groupIDs == ids }) {
                    a = same
                } else if let i = p.arrangements.firstIndex(where: { $0.name == arrName && !keep.contains($0.id) }) {
                    p.arrangements[i].groupIDs = ids
                    a = p.arrangements[i]
                } else {
                    a = Arrangement(name: LibraryBundle.unique(arrName, taken: Set(p.arrangements.map { $0.name.lowercased() })), groupIDs: ids)
                    p.arrangements.append(a)
                }
                p.arrangementID = a.id
                notes.append("arrangement \(a.name)")
            }
        }
        store.update(p)
        return (p, notes.joined(separator: ", "))
    }
}

/// Planning Center for the assistant.
@MainActor
enum PlanningCenterTools {
    typealias Outcome = AssistantTools.Outcome

    nonisolated(unsafe) static let definitions: [[String: Any]] = [[
        "name": "planning_center", "eager_input_streaming": true,
        "description": """
            Planning Center Services. find_template reads the church's recent and coming plans and returns the usual \
            service it finds in them, with what the next plan holds; show it to the operator and ask what to import and \
            whether to keep it as a template. save_template keeps it as a template playlist, once they say yes. \
            Until there is a default template, import without songs_only, items or template imports nothing and \
            returns the same findings to ask about first. status says whether it's connected; service_types lists them; plans lists a \
            service type's coming plans and the last ones held; import makes the plan (the next one unless plan is given) into a playlist, \
            songs matched to the library or built from Planning Center's lyrics and chord charts, each with its key and \
            arrangement. By default (the operator's setting) only the songs come over, under the header the \
            default template keeps for them, and the rest of the service comes from the template. A song the plan has later, after \
            the message say, goes under that line when the template has it, and a line between two songs comes with them; songs_only false brings the whole \
            plan (headers and other items) instead, without a template. Importing the same plan again updates its \
            playlist while nobody has changed it; once someone has, it stays as it is and the import makes a new playlist beside it. \
            update true puts the plan's songs in the changed one instead; use it only when the operator asks for that.
            """,
        "input_schema": ["type": "object", "properties": [
            "action": ["type": "string", "enum": ["status", "service_types", "plans", "find_template", "save_template", "import"]],
            "service_type": ["type": "string", "description": "Name or id; the first one if omitted"],
            "plan": ["type": "string", "description": "Plan id from plans; the next plan if omitted"],
            "songs_only": ["type": "boolean", "description": "For import: only the songs (true) or the whole plan (false). Omit to follow the operator's setting"],
            "items": ["type": "array", "items": ["type": "string"], "description": "Titles the operator picked. For import: bring the songs and only these other items of the plan, in the plan's order, without a template. For save_template: only these lines of the usual service (those of some weeks can be named too); omit for every usual line"],
            "name": ["type": "string", "description": "For save_template: the template's name"],
            "songs_under": ["type": "string", "description": "For save_template: the header or line of the usual service the songs go under, when the operator picked another than the one found"],
            "default": ["type": "boolean", "description": "For save_template: new services start from it. Omit to make it the default only when there is none"],
            "update": ["type": "boolean", "description": "For import: update the plan's playlist even though it was changed here. With songs only, what was added around the songs stays; the whole plan replaces everything in it. Omit to keep it and make a new one"],
            "template": ["type": "string", "description": "For import with songs only: the template playlist (id or name) the service starts from; omit for the default template, \"none\" for none"],
        ], "required": ["action"]],
    ]]

    static func run(_ input: [String: Any]) async throws -> Outcome {
        switch input["action"] as? String ?? "status" {
        case "service_types":
            let t = try await PlanningCenter.serviceTypes()
            return Outcome(text: t.map { "\($0.name) (id \($0.id))" }.joined(separator: "\n"))
        case "plans":
            let type = try await PlanningCenter.serviceType(input["service_type"] as? String)
            func list(_ plans: [PlanningCenter.Plan]) -> String {
                plans.map { "\($0.dates) \($0.title.isEmpty ? "" : "· \($0.title) ")(id \($0.id))" }.joined(separator: "\n")
            }
            let coming = try await PlanningCenter.plans(type.id), held = try await PlanningCenter.plans(type.id, past: true)
            return Outcome(text: "\(type.name):\n" + (coming.isEmpty ? "No coming plans." : list(coming))
                + (held.isEmpty ? "" : "\nAlready held, latest first:\n" + list(held)))
        case "find_template":
            return Outcome(text: try await PlanningCenter.proposal(serviceType: input["service_type"] as? String, plan: input["plan"] as? String), summary: "Read the Planning Center plans")
        case "save_template":
            let t = try await PlanningCenter.saveTemplate(serviceType: input["service_type"] as? String, name: input["name"] as? String,
                                                          titles: input["items"] as? [String], songsUnder: input["songs_under"] as? String,
                                                          makeDefault: input["default"] as? Bool)
            return Outcome(text: t, summary: "Saved a playlist template")
        case "import":
            // The operator chooses first: nothing comes in until they said what, or keep a default template.
            let chosen = input["songs_only"] is Bool || input["items"] is [String] || (input["template"] as? String)?.isEmpty == false
            if !chosen, PlaylistTemplates.defaultTemplate == nil, Store.shared.show.planningCenterSongsOnly {
                return Outcome(text: try await PlanningCenter.proposal(serviceType: input["service_type"] as? String, plan: input["plan"] as? String), summary: "Asking what to import")
            }
            let r = try await PlanningCenter.importPlan(serviceType: input["service_type"] as? String, plan: input["plan"] as? String,
                                                        songsOnly: input["songs_only"] as? Bool, template: input["template"] as? String,
                                                        items: input["items"] as? [String], update: input["update"] as? Bool ?? false)
            return Outcome(text: "Made the playlist \(r.playlist).\n" + r.lines.joined(separator: "\n"), summary: "Planning Center: \(r.playlist)")
        default:
            return Outcome(text: PlanningCenter.signedIn ? "Planning Center is connected." : "Planning Center isn't connected. The church adds a Personal Access Token in Settings, General, Planning Center.")
        }
    }
}
