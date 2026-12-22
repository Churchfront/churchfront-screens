import SwiftUI

/// The open playlist's background, under its name: what it is, a button to choose it, and a place to drop one.
struct PlaylistBackgroundRow: View {
    var playlist: Playlist
    var store = Store.shared
    @State private var dropping = false

    private var pictures: [MediaRef] { store.show.media.filter { [.image, .video, .color].contains($0.kind) } }

    var body: some View {
        HStack(spacing: 9) {
            thumb
            VStack(alignment: .leading, spacing: 1) {
                Text("Background").font(Signal.sans(11, .semibold)).foregroundStyle(Signal.inkMuted)
                Text(playlist.background?.name ?? "None. Drop one here").font(Signal.sans(11))
                    .foregroundStyle(Signal.inkSubtle).lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Menu {
                Button("Choose a file…") {
                    if let p = pickFile(), let m = MediaRef.from(url: URL(fileURLWithPath: p)) { set(m) }
                }
                if !pictures.isEmpty {
                    Menu("From the media bin") { ForEach(pictures) { m in Button(m.name) { set(m) } } }
                }
                if playlist.background != nil {
                    Divider()
                    Button("Remove") { set(nil) }
                }
            } label: {
                Text(playlist.background == nil ? "Choose" : "Change").font(Signal.sans(11, .semibold)).foregroundStyle(Signal.ink)
                    .padding(.horizontal, 10).frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(Signal.surfaceRaised))
                    .overlay(RoundedRectangle(cornerRadius: Signal.rSM).stroke(Signal.line))
                    .contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        }
        .padding(5)
        .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(dropping ? Signal.accent.opacity(0.16) : .clear))
        .overlay(RoundedRectangle(cornerRadius: Signal.rSM).stroke(dropping ? Signal.accent : .clear))
        .contentShape(Rectangle())
        // A tile from Media, or a file from Finder.
        .dropDestination(for: SlideCommand.self) { dropped, _ in
            guard let m = dropped.lazy.compactMap(\.media).first(where: { $0.kind != .audio }) else { return false }
            return PlaylistBackground.set(m, for: playlist.id)
        } isTargeted: { dropping = $0 }
        .help("Shown behind the slides of this playlist that have no picture or video of their own")
    }

    @ViewBuilder private var thumb: some View {
        let edge = RoundedRectangle(cornerRadius: 3)
        Group {
            if let m = playlist.background {
                if MediaCheck.isMissing(m) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(Signal.warning).help("Missing: \(m.path)")
                } else {
                    CanvasFit { SlideMediaStill(media: m) }
                }
            } else {
                Image(systemName: "photo").font(.system(size: 11)).foregroundStyle(Signal.inkSubtle)
            }
        }
        .frame(width: 48, height: 27)
        .clipShape(edge)
        .overlay(edge.strokeBorder(Signal.line, style: StrokeStyle(lineWidth: 1, dash: playlist.background == nil ? [3, 2] : [])))
    }

    private func set(_ m: MediaRef?) { PlaylistBackground.set(m, for: playlist.id) }
}
