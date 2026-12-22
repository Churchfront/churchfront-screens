import SwiftUI

/// Set to show the template sheet: for a playlist to make a template from, or a template to change.
struct TemplateRequest: Identifiable {
    let id = UUID()
    var playlistID: UUID
    var makeDefault = false
}

/// What a template keeps of a playlist, and the header an import puts the songs under. Ticking a header ticks what
/// is under it.
struct TemplateSheet: View {
    @State var draft: PlaylistTemplates.Draft
    @Environment(\.dismiss) private var dismiss
    var store = Store.shared

    var body: some View {
        let sections = draft.sections
        VStack(alignment: .leading, spacing: 12) {
            Caps(draft.isNew ? "Save as template" : "Edit template")
            Text("Tick what every service keeps (a header brings what is under it), and choose the header imported songs go under.")
                .font(Signal.bodySm).foregroundStyle(Signal.inkMuted).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Text("Name").font(Signal.sans(12)).foregroundStyle(Signal.inkMuted)
                TextField("Name", text: $draft.name).textFieldStyle(.roundedBorder)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(sections) { s in
                        if let h = s.header {
                            headerRow(h)
                            if draft.songsUnder == h.id { songsRow }
                        }
                        ForEach(s.items) { itemRow($0, indented: s.header != nil) }
                    }
                    if draft.songsUnder == nil { newHeaderRow; songsRow }
                }
                .padding(.vertical, 6)
            }
            .frame(height: min(400, CGFloat(draft.source.items.count + (draft.songsUnder == nil ? 2 : 1)) * 30 + 12))
            .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(Signal.surfaceSunken))
            .overlay(RoundedRectangle(cornerRadius: Signal.rSM).stroke(Signal.line))
            Toggle("Default template: new playlists and imports start from it", isOn: $draft.makeDefault).toggleStyle(.checkbox)
                .font(Signal.sans(12))
            HStack {
                if draft.isNew {
                    Text("\(draft.source.name) stays as it is.").font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).lineLimit(1)
                }
                Spacer()
                PillButton(title: "Cancel", quiet: true) { dismiss() }.keyboardShortcut(.cancelAction)
                PillButton(title: "Save", prominent: true) {
                    PlaylistTemplates.save(draft)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 520)
        .background(Signal.surface)
    }

    private func headerRow(_ h: PlaylistItem) -> some View {
        let songsHere = draft.songsUnder == h.id
        return HStack(spacing: 8) {
            Toggle(isOn: Binding(get: { draft.keep.contains(h.id) }, set: { draft.setHeader(h.id, $0) })) {
                Text(PlaylistTemplates.title(h).uppercased()).font(Signal.sans(11, .bold)).tracking(0.8)
                    .foregroundStyle(draft.keep.contains(h.id) ? Signal.ink : Signal.inkSubtle).lineLimit(1)
            }
            .toggleStyle(.checkbox)
            .disabled(songsHere)
            .help(songsHere ? "The songs go here. Choose another header for them to leave this one out." : "Keep this header and what is under it")
            Spacer(minLength: 8)
            if draft.canTakeSongs(h.id) {
                Button { draft.setSongsUnder(h.id) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: songsHere ? "checkmark" : "music.note").font(.system(size: 10, weight: .semibold))
                        Text(songsHere ? "Songs go here" : "Put songs here").font(Signal.sans(11, songsHere ? .semibold : .medium))
                    }
                    .foregroundStyle(songsHere ? Signal.accent : Signal.ink)
                    .frame(width: 116, height: 22)
                    .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(songsHere ? Signal.accentSoft : Signal.surfaceRaised))
                    .overlay(RoundedRectangle(cornerRadius: Signal.rSM).stroke(songsHere ? Signal.accent : Signal.lineStrong, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(songsHere ? "Imported songs go under this header" : "Put imported songs under this header")
                .accessibilityLabel("Imported songs go under \(PlaylistTemplates.title(h))")
                .accessibilityAddTraits(songsHere ? .isSelected : [])
            }
        }
        .padding(.horizontal, 10).frame(height: 30)
    }

    private func itemRow(_ i: PlaylistItem, indented: Bool) -> some View {
        Toggle(isOn: Binding(get: { draft.keep.contains(i.id) }, set: { draft.setItem(i.id, $0) })) {
            Text(PlaylistTemplates.title(i)).font(Signal.sans(12))
                .foregroundStyle(draft.keep.contains(i.id) ? Signal.ink : Signal.inkSubtle).lineLimit(1)
        }
        .toggleStyle(.checkbox)
        .padding(.leading, indented ? 32 : 10).padding(.trailing, 10)
        .frame(maxWidth: .infinity, alignment: .leading).frame(height: 30)
    }

    /// The place imported songs take, shown where they will be.
    private var songsRow: some View {
        HStack(spacing: 7) {
            Image(systemName: "music.note.list").font(.system(size: 11))
            Text("Imported songs appear here").font(Signal.sans(12))
            Spacer(minLength: 0)
        }
        .foregroundStyle(Signal.accent)
        .padding(.horizontal, 8).frame(height: 24)
        .overlay(RoundedRectangle(cornerRadius: Signal.rSM).stroke(Signal.accent.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        .padding(.leading, 32).padding(.trailing, 10).frame(height: 30)
    }

    /// No header chosen yet for the songs: they get one of their own at the end.
    private var newHeaderRow: some View {
        HStack {
            Text("\(PlaylistTemplates.worship) (a new header at the end)").font(Signal.sans(12).italic()).foregroundStyle(Signal.inkSubtle)
            Spacer()
        }
        .padding(.horizontal, 10).frame(height: 30)
    }
}
