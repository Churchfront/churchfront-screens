import SwiftUI

/// A titled card on a Settings page.
struct SettingsCard<Content: View>: View {
    var title: String
    var subtitle: String? = nil
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Signal.sans(14, .semibold))
                if let subtitle {
                    Text(subtitle).font(Signal.bodySm).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
                }
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Signal.surface))
        .overlay(RoundedRectangle(cornerRadius: Signal.rMD).stroke(Signal.line))
    }
}

/// Automation and Control: everything that drives CueScreens from outside, or that it follows.
/// Read top to bottom: what's listening now, the playback apps it follows, MIDI,
/// the network ports, then the mappings that turn a trigger into an action. The Sync tool in the
/// main window keeps the live status and the on and off switches; their setup is here.
struct ControlSettingsView: View {
    var store = Store.shared
    var services = ControlServices.shared
    var midi = MIDIService.shared
    @State private var learningID: UUID?
    @State private var showMap = false
    /// Engineer shows one part per page: what the app follows (Sync and timecode), MIDI, or the network.
    enum Part { case follow, midi, network }
    var part: Part? = nil
    @Environment(\.embeddedPage) private var embedded
    private func shows(_ p: Part) -> Bool { part == nil || part == p }
    /// One card on its own, for a Setup page's inspector.
    enum Piece { case playback, midiIn, cuesMap, network, triggers, guide, sections, proPresenter }
    var piece: Piece? = nil

    var body: some View {
        if let piece {
            pieceView(piece)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(Signal.ink)
                .onChange(of: store.show.control) { services.settingsChanged() }
        } else {
            full
        }
    }

    @ViewBuilder private func pieceView(_ p: Piece) -> some View {
        switch p {
        case .playback: playback
        case .midiIn: midiIn
        case .cuesMap: midiMapCard
        case .network: network
        case .triggers: mappings
        case .guide: SettingsCard(title: L10n.t("Guide track"), subtitle: L10n.t("Section calls heard on the guide track put up each section of the open song. Its input is on the Audio page.")) { GuideSection() }
        case .sections: SettingsCard(title: L10n.t("Sections and tempo from MIDI"), subtitle: L10n.t("A note or program change from the track app at each section puts up that section of the open song.")) { MIDISectionsSection() }
        case .proPresenter: SettingsCard(title: L10n.t("Follow ProPresenter"), subtitle: ProPresenterFollowSection.about) { ProPresenterFollowSection() }
        }
    }

    private var full: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if !embedded {
                    VStack(alignment: .leading, spacing: 4) {
                        Caps(L10n.t("System"), color: Signal.accent)
                        Text(L10n.t("AUTOMATION AND CONTROL")).font(Signal.title).tracking(-0.28)
                    }
                }
                if part == nil { status }
                if shows(.follow) {
                    if part == nil { Caps(L10n.t("Follow")).padding(.top, 6) }
                    playback
                    SettingsCard(title: L10n.t("Guide track"), subtitle: L10n.t("Section calls heard on the guide track put up each section of the open song. Its input is on the Audio page.")) {
                        GuideSection()
                    }
                }
                if shows(.midi) {
                    if part == nil { Caps(L10n.t("MIDI")).padding(.top, 6) }
                    midiIn
                    SettingsCard(title: L10n.t("Sections and tempo from MIDI"), subtitle: L10n.t("A note or program change from the track app at each section puts up that section of the open song.")) {
                        MIDISectionsSection()
                    }
                    midiMapCard
                }
                if shows(.network) {
                    if part == nil { Caps(L10n.t("Network")).padding(.top, 6) }
                    network
                }
                if part == nil || part == .midi {
                    Caps(L10n.t("Mappings")).padding(.top, 6)
                    mappings
                }
            }
            .padding(embedded ? 20 : 32)
            .frame(maxWidth: 980, alignment: .leading)
        }
        .background(Signal.bg)
        .foregroundStyle(Signal.ink)
        .onChange(of: store.show.control) { services.settingsChanged() }
    }

    // MARK: Status

    private func statusLine(_ name: String, _ text: String, on: Bool) -> some View {
        HStack(spacing: 10) {
            Circle().fill(on ? Signal.success : Signal.inkSubtle).frame(width: 7, height: 7)
            Text(L10n.t(name)).font(Signal.sans(13, .semibold)).frame(width: 150, alignment: .leading)
            Text(StatusText.text(text)).font(Signal.mono(12)).foregroundStyle(Signal.inkMuted).lineLimit(1)
            Spacer(minLength: 0)
        }
    }

    private var status: some View {
        let peers = PlaybackSync.shared.peers + PlaybackSync.shared.directors
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(["MIDI", "RossTalk", "TCP", "UDP", "OSC", "HTTP"], id: \.self) { k in
                let s = services.status[k] ?? "Off"
                statusLine(k, s, on: s != "Off")
            }
            statusLine("Playback", peers.isEmpty ? PlaybackSync.shared.status : "Following " + peers.joined(separator: ", "), on: !peers.isEmpty)
            if let url = services.remoteURL, let u = URL(string: url) {
                HStack(spacing: 10) {
                    Circle().fill(Signal.success).frame(width: 7, height: 7)
                    Text(L10n.t("Phone remote")).font(Signal.sans(13, .semibold)).frame(width: 150, alignment: .leading)
                    Link(url, destination: u).font(Signal.mono(12))
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.vertical, 12).padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Signal.surface))
    }

    // MARK: Playback and Director

    private var playback: some View {
        SettingsCard(title: "Playback and Churchfront Tracks", subtitle: "Churchfront Sync: a playback app (Churchfront Tracks) tells \(AppIdentity.name) the song and where it is, and the slides follow.") {
            port("Churchfront Sync", \.syncEnabled, \.syncPort)
            Toggle(L10n.t("Slides follow the tracks"), isOn: bind(\.followPlayback)).toggleStyle(.switch).controlSize(.small)
            Toggle(L10n.t("Services follow Churchfront Tracks' setlists"), isOn: bind(\.syncServicesWithDirector)).toggleStyle(.switch).controlSize(.small)
                .help(L10n.t("Each Churchfront Tracks setlist is a service here: its songs fill the service's Worship section in Churchfront Tracks' order. Everything else in the service stays yours."))
            Toggle(L10n.t("Make slides from a song's audio when it has none"), isOn: bind(\.makeSlidesFromAudio)).toggleStyle(.switch).controlSize(.small)
            HStack(spacing: 10) {
                Text(L10n.t("Churchfront Tracks address")).foregroundStyle(Signal.inkMuted).frame(width: 140, alignment: .leading)
                TextField(L10n.t("Found automatically"), text: bind(\.directorAddress)).textFieldStyle(.roundedBorder).frame(width: 220)
                    .help(L10n.t("Only when Churchfront Tracks is on a network Bonjour doesn't reach, such as another VLAN: its IP address."))
            }
            HStack(spacing: 10) {
                Text(L10n.t("Slides come up")).foregroundStyle(Signal.inkMuted).frame(width: 140, alignment: .leading)
                Stepper(value: Binding(get: { store.show.control.slideLead }, set: { v in store.editShow { $0.control.slideLead = (v * 10).rounded() / 10 } }),
                        in: 0...3, step: 0.1) {
                    Text(String(format: "%.1f s early", store.show.control.slideLead)).font(Signal.mono(12))
                }
                .help(L10n.t("How far ahead of the singing every timed slide comes up."))
            }
        }
    }

    // MARK: MIDI

    private var midiIn: some View {
        SettingsCard(title: L10n.t("MIDI in"), subtitle: L10n.t("From Playback, Lightkey, a controller, or the IAC bus on this Mac. Unticked sources are ignored.")) {
            Toggle(L10n.t("Listen to MIDI"), isOn: bind(\.midiEnabled)).toggleStyle(.switch).controlSize(.small)
            if midi.sourceNames.isEmpty { Text(L10n.t("No MIDI sources on this Mac")).foregroundStyle(Signal.inkSubtle) }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(midi.sourceNames, id: \.self) { n in
                    Toggle(n, isOn: Binding(get: { store.show.control.midiSources.isEmpty || store.show.control.midiSources.contains(n) }, set: { on in
                        store.editShow { s in
                            var list = s.control.midiSources.isEmpty ? midi.sourceNames : s.control.midiSources
                            if on { if !list.contains(n) { list.append(n) } } else { list.removeAll { $0 == n } }
                            s.control.midiSources = Set(list) == Set(midi.sourceNames) ? [] : list
                        }
                        services.settingsChanged()
                    })).toggleStyle(.checkbox)
                }
            }
            if !midi.recent.isEmpty {
                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.t("Last received")).font(Signal.sans(11)).foregroundStyle(Signal.inkMuted)
                    ForEach(midi.recent.suffix(5), id: \.self) { Text($0).font(Signal.mono(11)).foregroundStyle(Signal.inkSubtle) }
                }
            }
        }
    }

    // MARK: Network

    private var network: some View {
        SettingsCard(title: L10n.t("Network control"), subtitle: L10n.t("Companion, Stream Deck, a switcher's RossTalk, or another Cue app. TCP, UDP, RossTalk, OSC and HTTP take the same words: next, previous, clear all, look <name>, macro <name>, group <name>, slide <n>, item <n>, stage <text>. OSC addresses work the same way, like /next or /look/Service.")) {
            port("RossTalk", \.rossTalkEnabled, \.rossTalkPort)
            port("TCP text", \.tcpEnabled, \.tcpPort)
            port("UDP text", \.udpEnabled, \.udpPort)
            port("OSC", \.oscEnabled, \.oscPort)
            port("HTTP and phone remote", \.httpEnabled, \.httpPort)
            port("Presentation API (for apps built to drive ProPresenter's published API)", \.proPresenterAPIEnabled, \.proPresenterAPIPort)
            HStack(spacing: 10) {
                Text(L10n.t("Remote password")).foregroundStyle(Signal.inkMuted).frame(width: 140, alignment: .leading)
                SecureField(L10n.t("Needed for the phone remote"), text: bind(\.remotePassword)).textFieldStyle(.roundedBorder).frame(width: 220)
            }
        }
    }

    // MARK: Mappings

    private var mappings: some View {
        SettingsCard(title: L10n.t("Triggers"), subtitle: L10n.t("A MIDI note, a RossTalk GPI or custom control, a text line or an OSC address that runs an action. Learn listens for the next MIDI message.")) {
            if store.show.mappings.isEmpty {
                Text(L10n.t("No triggers yet.")).foregroundStyle(Signal.inkSubtle)
            }
            ForEach(store.showBinding.mappings) { $m in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Toggle("", isOn: $m.enabled).labelsHidden()
                        TriggerEditor(trigger: $m.trigger)
                        Button(learningID == m.id ? L10n.t("Listening") : L10n.t("Learn")) { learn(m.id) }
                        Button(role: .destructive) { store.editShow { $0.mappings.removeAll { $0.id == m.id } } } label: { Image(systemName: "trash") }
                            .help(L10n.t("Delete this mapping"))
                            .buttonStyle(.borderless)
                    }
                    ActionEditor(action: $m.action)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(Signal.surfaceRaised))
            }
            Menu(L10n.t("Add trigger")) {
                Button(L10n.t("MIDI note")) { add(.midiNote(channel: nil, note: 60)) }
                Button(L10n.t("MIDI CC")) { add(.midiCC(channel: nil, cc: 20, value: nil)) }
                Button(L10n.t("MIDI program change")) { add(.midiProgram(channel: nil, program: 0)) }
                Button(L10n.t("RossTalk GPI")) { add(.rossGPI(1)) }
                Button(L10n.t("RossTalk custom control")) { add(.rossCC(bank: 1, number: 1)) }
                Button(L10n.t("Text line")) { add(.text("go")) }
                Button(L10n.t("OSC address")) { add(.osc("/go")) }
            }.fixedSize()
        }
    }

    // MARK: Helpers

    private func bind<T>(_ kp: WritableKeyPath<ControlSettings, T>) -> Binding<T> {
        Binding(get: { store.show.control[keyPath: kp] }, set: { v in store.editShow { $0.control[keyPath: kp] = v } })
    }

    // MARK: MIDI note map

    private var midiMapCard: some View {
        let m = store.show.control.midiMap
        return SettingsCard(title: L10n.t("MIDI note map"), subtitle: L10n.t("Notes on one channel run a function; for everything but the clears, the note's velocity is the number of the thing (1 to 127): Select playlist 2, Select playlist item 4 (numbered as the playlist shows, headers included), Trigger slide 1. The default numbers follow the layout in ProPresenter's published MIDI settings, so controllers and shows set up for that layout work here.")) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { mapControls(m); Spacer() }
                VStack(alignment: .leading, spacing: 8) { mapControls(m) }
            }
            DisclosureGroup(isExpanded: $showMap) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(MIDIMapFunction.Section.allCases, id: \.self) { sec in
                        Text(sec.rawValue).font(Signal.sans(11, .semibold)).foregroundStyle(Signal.inkMuted).padding(.top, 6)
                        ForEach(MIDIMapFunction.allCases.filter { $0.section == sec }) { f in
                            HStack(spacing: 8) {
                                Text(f.title).frame(width: 220, alignment: .leading)
                                TextField("", value: noteBinding(f), format: .number).frame(width: 52).multilineTextAlignment(.trailing)
                                Text(MIDIMapFunction.noteName(m.note(f) ?? -1))
                                    .font(Signal.mono(11)).foregroundStyle(Signal.inkSubtle).frame(width: 34, alignment: .leading)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                    Button(L10n.t("Reset to the default numbers")) { store.editShow { $0.control.midiMap.notes = [:]; $0.control.midiMap.base = 100 } }
                        .buttonStyle(.link).padding(.top, 6)
                }
                .padding(.top, 6)
            } label: {
                Text(L10n.t("Notes for each function")).font(Signal.sans(12, .semibold)).foregroundStyle(Signal.inkMuted)
            }
        }
    }

    @ViewBuilder private func mapControls(_ m: MIDIMap) -> some View {
        Toggle(L10n.t("Answer these notes"), isOn: mapBinding(\.enabled)).toggleStyle(.switch).controlSize(.small)
        Picker(L10n.t("Channel"), selection: mapBinding(\.channel)) {
            ForEach(1...16, id: \.self) { Text("\($0)").tag($0) }
        }.fixedSize()
        Picker(L10n.t("From"), selection: mapBinding(\.source)) {
            Text(L10n.t("Any MIDI source")).tag("")
            ForEach(Array(Set(midi.sourceNames + (m.source.isEmpty ? [] : [m.source]))).sorted(), id: \.self) { Text($0).tag($0) }
        }.fixedSize()
    }

    private func mapBinding<T>(_ kp: WritableKeyPath<MIDIMap, T>) -> Binding<T> {
        Binding(get: { store.show.control.midiMap[keyPath: kp] }, set: { v in store.editShow { $0.control.midiMap[keyPath: kp] = v } })
    }

    /// A note from 0 to 127; anything else turns the function off.
    private func noteBinding(_ f: MIDIMapFunction) -> Binding<Int> {
        Binding(get: { store.show.control.midiMap.note(f) ?? -1 },
                set: { v in store.editShow { $0.control.midiMap.notes[f.rawValue] = (0...127).contains(v) ? v : -1 } })
    }

    private func port(_ title: String, _ on: WritableKeyPath<ControlSettings, Bool>, _ p: WritableKeyPath<ControlSettings, Int>) -> some View {
        HStack(spacing: 10) {
            Toggle(title, isOn: bind(on)).toggleStyle(.switch).controlSize(.small)
            Spacer()
            Text(L10n.t("Port")).font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
            TextField("", value: bind(p), format: .number.grouping(.never)).frame(width: 70).textFieldStyle(.roundedBorder)
        }
    }

    private func add(_ t: ControlTrigger) {
        store.editShow { $0.mappings.append(ControlMapping(trigger: t, action: .next)) }
    }

    private func learn(_ id: UUID) {
        learningID = id
        midi.learn = { trigger in
            Task { @MainActor in
                store.editShow { s in if let i = s.mappings.firstIndex(where: { $0.id == id }) { s.mappings[i].trigger = trigger } }
                learningID = nil
            }
        }
    }
}

struct TriggerEditor: View {
    @Binding var trigger: ControlTrigger
    var body: some View {
        HStack(spacing: 6) {
            switch trigger {
            case .midiNote(let ch, let n):
                Text(L10n.t("Note")); num(n) { trigger = .midiNote(channel: ch, note: $0) }; channel(ch) { trigger = .midiNote(channel: $0, note: n) }
            case .midiCC(let ch, let cc, let v):
                Text(L10n.t("CC")); num(cc) { trigger = .midiCC(channel: ch, cc: $0, value: v) }; channel(ch) { trigger = .midiCC(channel: $0, cc: cc, value: v) }
            case .midiProgram(let ch, let p):
                Text(L10n.t("Program")); num(p) { trigger = .midiProgram(channel: ch, program: $0) }; channel(ch) { trigger = .midiProgram(channel: $0, program: p) }
            case .rossGPI(let n):
                Text(L10n.t("GPI")); num(n) { trigger = .rossGPI($0) }
            case .rossCC(let b, let n):
                Text(L10n.t("CC")); num(b) { trigger = .rossCC(bank: $0, number: n) }; Text(":"); num(n) { trigger = .rossCC(bank: b, number: $0) }
            case .text(let s):
                Text(L10n.t("Text")); TextField("", text: Binding(get: { s }, set: { trigger = .text($0) })).frame(width: 140)
            case .osc(let a):
                Text(L10n.t("OSC")); TextField("", text: Binding(get: { a }, set: { trigger = .osc($0) })).frame(width: 140)
            }
        }
        .font(.caption)
    }
    private func num(_ v: Int, _ set: @escaping (Int) -> Void) -> some View {
        TextField("", value: Binding(get: { v }, set: set), format: .number.grouping(.never)).frame(width: 46)
    }
    private func channel(_ ch: Int?, _ set: @escaping (Int?) -> Void) -> some View {
        Picker("", selection: Binding(get: { ch ?? 0 }, set: { set($0 == 0 ? nil : $0) })) {
            Text(L10n.t("any ch")).tag(0)
            ForEach(1...16, id: \.self) { Text("ch \($0)").tag($0) }
        }.labelsHidden().frame(width: 80)
    }
}

/// The status a service reports, in the app's language. The services report fixed words, with a port,
/// a name or an error after them; the words are translated and the rest is kept as it is.
/// The status "Off" is compared in code, so the value itself is never changed, only the text shown.
enum StatusText {
    static let prefixes = ["Starting on ", "Listening on ", "Waiting for the network: ", "Could not listen on ",
                           "Can't listen on ", "Can't listen: ", "CoreMIDI error ", "Following ", "Listening to "]

    static func text(_ s: String) -> String {
        if s == "Off" || s == "No MIDI sources" { return L10n.t(s) }
        for p in prefixes where s.hasPrefix(p) { return L10n.t(p) + String(s.dropFirst(p.count)) }
        return s
    }
}
