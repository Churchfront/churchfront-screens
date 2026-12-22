import Foundation

/// A playlist's own background: a picture, video or color behind the slides that bring none, so a song without a
/// background doesn't keep the one before it (or nothing).
///
/// A background a slide brings still runs on under the slides after it, as it does without this: the playlist's plays
/// up to the first slide of a presentation that has one. Announcements keep to their own.
@MainActor
enum PlaylistBackground {
    /// Whether a slide decides what is on the media layer: its own picture or video, or an action that plays or clears one.
    nonisolated static func decides(_ s: Slide) -> Bool {
        if let m = s.media, m.kind != .audio { return true }
        return s.actions.contains {
            switch $0 {
            case .playMedia(let m): m.kind != .audio
            case .clear(let layer): layer == .media
            case .clearAll, .clearToLogo: true
            default: false
            }
        }
    }

    /// How many slides from the start of a presentation the playlist's background is behind.
    static func count(_ p: Presentation, _ order: [PlaySlide], in pl: Playlist?) -> Int {
        guard pl?.background != nil, p.kind != .announcement else { return 0 }
        return order.firstIndex { decides($0.slide) } ?? order.count
    }

    /// The background to play when `cue` goes live, or nil to leave the media layer as it is. Within one item of the
    /// playlist, what the operator played or cleared by hand stays; the next item starts with its background again.
    static func toPlay(for cue: Live.Cue, _ p: Presentation, _ order: [PlaySlide], live: Live) -> MediaRef? {
        guard let pl = Store.shared.playlist(cue.playlistID), let b = pl.background,
              cue.index < count(p, order, in: pl) else { return nil }
        let sameItem = live.slide.map { $0.presentationID == cue.presentationID && $0.playlistID == cue.playlistID && $0.itemIndex == cue.itemIndex } ?? false
        if sameItem, live.media.map({ !$0.showsSame(as: live.slideMedia) }) ?? true { return nil }
        return b
    }

    /// A background as a playlist keeps it: its own copy, and a video that repeats.
    nonisolated static func prepared(_ m: MediaRef) -> MediaRef {
        var b = m
        b.id = UUID()
        if b.kind == .video { b.loop = true }
        return b
    }

    /// Sets or takes off (nil) a playlist's background. False when it can't be one, or the playlist is locked.
    @discardableResult static func set(_ m: MediaRef?, for id: UUID) -> Bool {
        guard m?.kind != .audio, UIState.shared.allows(.editPlaylist) else { return false }
        Store.shared.editShow { s in
            if let i = s.playlists.firstIndex(where: { $0.id == id }) { s.playlists[i].background = m.map(prepared) }
        }
        return true
    }
}
