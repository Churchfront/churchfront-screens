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
            Text("Tick what every service keeps. A header brings what is under it.")
                .font(Signal.bodySm).foregroundStyle(Signal.inkMuted)
            HStack(spacing: 10) {
                Text("Name").font(Signal.sans(12)).foregroundStyle(Signal.inkMuted)
                TextField("Name", text: $draft.name).textFieldStyle(.roundedBorder)
            }
            HStack { Caps("Keep"); Spacer(); Caps("Songs go under") }.padding(.horizontal, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(sections) { s in
                        if let h = s.header { headerRow(h) }
                        ForEach(s.items) { itemRow($0, indented: s.header != nil) }
                    }
                    if draft.songsUnder == nil { newHeaderRow }
                }
                .padding(.vertical, 6)
            }
            .frame(height: min(400, CGFloat(draft.source.items.count + (draft.songsUnder == nil ? 1 : 0)) * 28 + 12))
            .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(Signal.surfaceSunken))
            .overlay(RoundedRectangle(cornerRadius: Signal.rSM).stroke(Signal.line))
            Text(draft.place).font(Signal.sans(12, .medium)).foregroundStyle(Signal.ink)
                .fixedSize(horizontal: false, vertical: true)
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
                    Image(systemName: songsHere ? "largecircle.fill.circle" : "circle").font(.system(size: 13))
                        .foregroundStyle(songsHere ? Signal.accent : Signal.inkSubtle)
                        .frame(width: 28, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Put the imported songs under this header")
                .accessibilityLabel("Songs go under \(PlaylistTemplates.title(h))")
                .accessibilityAddTraits(songsHere ? .isSelected : [])
            }
        }
        .padding(.horizontal, 10).frame(height: 28)
    }

    private func itemRow(_ i: PlaylistItem, indented: Bool) -> some View {
        Toggle(isOn: Binding(get: { draft.keep.contains(i.id) }, set: { draft.setItem(i.id, $0) })) {
            Text(PlaylistTemplates.title(i)).font(Signal.sans(12))
                .foregroundStyle(draft.keep.contains(i.id) ? Signal.ink : Signal.inkSubtle).lineLimit(1)
        }
        .toggleStyle(.checkbox)
        .padding(.leading, indented ? 32 : 10).padding(.trailing, 10)
        .frame(maxWidth: .infinity, alignment: .leading).frame(height: 28)
    }

    /// No header chosen yet for the songs: they get one of their own at the end.
    private var newHeaderRow: some View {
        HStack {
            Text("\(PlaylistTemplates.worship) (a new header at the end)").font(Signal.sans(12).italic()).foregroundStyle(Signal.inkSubtle)
            Spacer()
            Image(systemName: "largecircle.fill.circle").font(.system(size: 13)).foregroundStyle(Signal.accent).frame(width: 28)
        }
        .padding(.horizontal, 10).frame(height: 28)
    }
}
