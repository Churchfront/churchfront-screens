import Foundation

/// A playlist's background: the picture or video behind every slide of the service that has none of its own.
///
/// A slide without media keeps what the slides before it in its presentation put up (one loop on a song's first
/// slide runs through the song), so "none of its own" means neither the slide nor an enabled one before it brings
/// any. A slide with a picture or video placed on it (sermon pages dropped in as images) goes without too, but only
/// that slide. Announcements play on their own layer and take no part.
extension Playlist {
    /// The background behind slide `index` of `order`, a presentation in its play order, or nil when the slide has its own.
    func backdrop(behind index: Int, of order: [PlaySlide], in p: Presentation) -> MediaRef? {
        guard let background, p.kind != .announcement, !Self.hasOwn(index, of: order),
              order.first(where: { $0.index == index })?.slide.hasPicture != true else { return nil }
        return background
    }

    static func hasOwn(_ index: Int, of order: [PlaySlide]) -> Bool {
        order.contains { $0.index <= index && ($0.slide.enabled || $0.index == index) && $0.slide.setsMediaLayer }
    }
}

extension Slide {
    /// Whether a picture or video is placed on the slide itself, as an object or filling one.
    var hasPicture: Bool {
        elements.contains {
            if case .media(let m)? = $0.source, m.kind != .audio { return true }
            return switch $0.kind {
            case .image: $0.imagePath != nil || $0.media != nil
            case .media: $0.media != nil || $0.imagePath != nil
            case .text, .shape: false
            }
        }
    }

    /// Whether going live puts something on the media layer, or clears it on purpose.
    var setsMediaLayer: Bool {
        if let media, media.kind != .audio { return true }
        return actions.contains {
            switch $0 {
            case .playMedia(let m): m.kind != .audio
            case .clear(.media): true
            default: false
            }
        }
    }
}

@MainActor
extension Store {
    /// Sets a playlist's background, or takes it off with nil. A video loops. A file the media bin lacks goes in it,
    /// as one dropped on a slide does. False for a sound, which has no picture.
    @discardableResult
    func setBackground(_ m: MediaRef?, ofPlaylist id: UUID) -> Bool {
        guard m?.kind != .audio, show.playlists.contains(where: { $0.id == id }) else { return false }
        editShow { s in
            guard let i = s.playlists.firstIndex(where: { $0.id == id }) else { return }
            s.playlists[i].background = m.map { var b = $0; b.id = UUID(); if b.kind == .video { b.loop = true }; return b }
            if let m, [.image, .video].contains(m.kind), !s.media.contains(where: { $0.path == m.path }) { s.media.append(m) }
        }
        return true
    }
}
