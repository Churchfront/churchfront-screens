import SwiftUI

/// The playlist's background, under its name: what plays behind slides that have none of their own. Click to choose,
/// or drop a picture or video on it from Media or Finder.
struct PlaylistBackgroundBar: View {
    var playlist: Playlist
    var store = Store.shared
    var live = Live.shared
    var library = MediaLibrary.shared
    @State private var targeted = false

    private var background: MediaRef? { playlist.background }
    private var missing: Bool { MediaCheck.isMissing(background) }

    var body: some View {
        Menu { choices } label: {
            HStack(spacing: 9) {
                picture
                    .frame(width: 40, height: 22.5)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(Signal.lineStrong, lineWidth: 1))
                Text("Background").font(Signal.sans(11, .semibold)).foregroundStyle(Signal.inkMuted)
                Text(missing ? "File missing" : background?.name ?? "None")
                    .font(Signal.sans(11)).foregroundStyle(missing ? Signal.warning : background == nil ? Signal.inkSubtle : Signal.ink)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Signal.inkSubtle)
            }
            .padding(.horizontal, 7).frame(height: 32)
            .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(targeted ? Signal.accentSoft : Signal.surfaceRaised.opacity(0.6)))
            .overlay(RoundedRectangle(cornerRadius: Signal.rSM).stroke(targeted ? Signal.accent : Signal.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .dropDestination(for: SlideCommand.self) { items, _ in
            guard let m = items.compactMap(\.media).first(where: { $0.kind != .audio }) else { return false }
            return set(m)
        } isTargeted: { targeted = $0 }
        .help("Plays behind every slide of this playlist that has no background of its own. Click to choose, or drop a picture or video here.")
        .accessibilityLabel("Playlist background: \(background?.name ?? "None")")
    }

    @ViewBuilder private var picture: some View {
        ZStack {
            Color.black
            if let m = background {
                if m.kind == .color { (RGBA(hex: m.path) ?? .black).color }
                else if let img = library.thumb(m) { Image(nsImage: img).resizable().aspectRatio(contentMode: .fill) }
                else { Image(systemName: m.kind == .image ? "photo" : "film").font(.system(size: 9)).foregroundStyle(Signal.inkSubtle) }
            } else {
                Image(systemName: "photo").font(.system(size: 9)).foregroundStyle(Signal.inkSubtle)
            }
        }
    }

    @ViewBuilder private var choices: some View {
        Button("Choose a file…") {
            guard UIState.shared.allows(.editPlaylist), let path = pickFile(), let m = MediaRef.from(url: URL(fileURLWithPath: path)) else { return }
            set(m)
        }
        if let m = live.media, m.kind != .audio, !m.showsSame(as: background) {
            Button("Use what is playing: \(m.name)") { set(m) }
        }
        let bin = store.show.media.filter { $0.kind != .audio }
        if !bin.isEmpty {
            Menu("From the media bin") {
                ForEach(bin) { m in Button(m.name) { set(m) } }
            }
        }
        if background != nil {
            Divider()
            Button("Remove background") { set(nil) }
        }
    }

    @discardableResult private func set(_ m: MediaRef?) -> Bool {
        guard UIState.shared.allows(.editPlaylist) else { return false }
        return store.setBackground(m, ofPlaylist: playlist.id)
    }
}
