import SwiftUI

// A playlist's slides at places worked out beforehand. A lazy grid per item inside one lazy stack only guesses the heights off the
// screen, and a far jump could keep changing the guesses for ever, so the app stopped answering. Here every height comes from the
// width and the slide size before anything is drawn, and a jump is one move to a known place.

/// How slides sit in a width: the columns and the size of one cell.
struct SlideFit: Equatable {
    static let padding: CGFloat = 14, gap: CGFloat = 14, rowGap: CGFloat = 16
    /// Under the picture: a space and the line with the number and the name.
    static let label: CGFloat = 17, labelGap: CGFloat = 5
    var width: CGFloat
    var columns: Int
    var cell: CGSize

    init(width: CGFloat, thumb: CGFloat) {
        self.width = width
        let w = max(60, width - 2 * Self.padding)
        columns = max(1, Int((w + Self.gap) / (max(60, thumb) + Self.gap)))
        let cw = (w - Self.gap * CGFloat(columns - 1)) / CGFloat(columns)
        cell = CGSize(width: cw, height: cw * 9 / 16 + Self.labelGap + Self.label)
    }

    func rows(_ count: Int) -> Int { (count + columns - 1) / columns }
    /// The height of `count` slides with the space around them.
    func height(_ count: Int) -> CGFloat {
        let r = CGFloat(rows(count))
        return r == 0 ? 2 * Self.padding : 2 * Self.padding + r * cell.height + (r - 1) * Self.rowGap
    }
    func frame(_ index: Int) -> CGRect {
        CGRect(x: Self.padding + CGFloat(index % columns) * (cell.width + Self.gap),
               y: Self.padding + CGFloat(index / columns) * (cell.height + Self.rowGap), width: cell.width, height: cell.height)
    }
    /// The rows that touch a stretch of the grid.
    func rows(touching lo: CGFloat, _ hi: CGFloat, of count: Int) -> Range<Int> {
        let n = rows(count), step = cell.height + Self.rowGap
        let a = min(n, max(0, Int(((lo - Self.padding) / step).rounded(.down))))
        let b = min(n, max(a, Int(((hi - Self.padding) / step).rounded(.up))))
        return a..<b
    }
}

/// Puts each view at the place it was given and asks none of them how big it would like to be. Stacks measure and line up
/// everything inside them, which is most of the time a far jump takes.
struct PinnedLayout: Layout {
    var size: CGSize
    struct Place: LayoutValueKey { static let defaultValue = CGRect.zero }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { size }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for v in subviews {
            let r = v[Place.self]
            v.place(at: CGPoint(x: b.minX + r.minX, y: b.minY + r.minY), anchor: .topLeading, proposal: ProposedViewSize(r.size))
        }
    }
    func explicitAlignment(of guide: HorizontalAlignment, in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? { nil }
    func explicitAlignment(of guide: VerticalAlignment, in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? { nil }
}

extension View {
    func pinned(_ r: CGRect) -> some View { layoutValue(key: PinnedLayout.Place.self, value: r) }
}

/// Where every item of a playlist sits in its slide view.
struct PlaylistPlan: Equatable {
    struct Row: Equatable, Identifiable {
        var id: UUID                // the playlist item's
        var item: Int               // its place in the playlist
        var y: CGFloat
        var height: CGFloat
        var header: CGFloat         // the part above the slides
        var slides: Int
    }
    var rows: [Row] = []
    var fit: SlideFit
    var height: CGFloat = 0

    static let header: CGFloat = 46, name: CGFloat = 30, media: CGFloat = 40

    /// `headers`: how tall an item's opened settings turned out, by item.
    @MainActor init(_ pl: Playlist, width: CGFloat, thumb: CGFloat, headers: [UUID: CGFloat], store: Store) {
        fit = SlideFit(width: width, thumb: thumb)
        var y: CGFloat = 0
        for (i, it) in pl.items.enumerated() {
            var row = Row(id: it.id, item: i, y: y, height: 0, header: 0, slides: 0)
            switch it.kind {
            case .placeholder: continue     // stays in the sidebar and the timeline, where it is filled
            case .header: row.height = Self.name
            case .media: row.height = Self.media
            case .presentation(let id):
                row.header = headers[it.id] ?? Self.header
                if let p = store.presentation(id) {
                    row.slides = p.playCount(p.arrangements.contains { $0.id == it.arrangementID } ? it.arrangementID : p.arrangementID)
                }
                row.height = row.header + fit.height(row.slides)
            }
            y += row.height
            rows.append(row)
        }
        height = y + 24
    }

    func row(_ id: UUID) -> Row? { rows.first { $0.id == id } }
    /// A slide's cell, by the item's place in the playlist and the slide's in the item.
    func cell(item: Int, slide: Int) -> CGRect? {
        guard let r = rows.first(where: { $0.item == item }), slide >= 0, slide < r.slides else { return nil }
        return fit.frame(slide).offsetBy(dx: 0, dy: r.y + r.header)
    }
    /// What is at a height, as an item and how far into it, to find the same place again after the sizes change.
    func place(at y: CGFloat) -> (id: UUID, part: CGFloat)? {
        guard let r = rows.last(where: { $0.y <= y }) ?? rows.first else { return nil }
        return (r.id, r.height > 0 ? min(1, max(0, (y - r.y) / r.height)) : 0)
    }
}

extension Presentation {
    /// How many slides an order plays, without making them.
    func playCount(_ arrangement: UUID?) -> Int {
        guard let a = arrangement, let arr = arrangements.first(where: { $0.id == a }) else { return groups.reduce(0) { $0 + $1.slides.count } }
        return arr.groupIDs.reduce(0) { n, id in n + (groups.first { $0.id == id }?.slides.count ?? 0) }
    }
}

/// The scroll view behind a SwiftUI one: where it is, and moving it to an exact place.
@MainActor @Observable
final class ScrollGrip {
    /// The stretch worth drawing: what is seen and a screen around it, in steps, so a scroll redraws only now and then.
    private(set) var near: ClosedRange<CGFloat> = 0...1600
    @ObservationIgnored fileprivate(set) weak var view: GripView?
    @ObservationIgnored private var waiting: (y: CGFloat, animated: Bool)?
    @ObservationIgnored private var asked = 0
    /// Where a scroll that is still moving will stop.
    @ObservationIgnored private var heading: CGFloat?
    private static let step: CGFloat = 200

    var top: CGFloat { view.flatMap { v in v.enclosingScrollView.map { v.convert($0.contentView.bounds, from: $0.contentView).minY } } ?? 0 }
    var seenHeight: CGFloat { view?.enclosingScrollView?.contentView.bounds.height ?? 0 }

    fileprivate func moved() {
        guard let v = view, let sv = v.enclosingScrollView else { return }
        if waiting != nil { land() }
        let b = v.convert(sv.contentView.bounds, from: sv.contentView), extra = max(180, b.height * 0.25)
        let lo = ((b.minY - extra) / Self.step).rounded(.down) * Self.step, hi = ((b.maxY + extra) / Self.step).rounded(.up) * Self.step
        if near.lowerBound != lo || near.upperBound != max(lo, hi) { near = lo...max(lo, hi) }
    }

    /// Puts a height at the top of the view (as near as the end allows).
    func go(to y: CGFloat, animated: Bool = false) { waiting = (y, animated); land() }

    /// Brings a cell into view: nothing moves while it and most of the row under it are seen; otherwise it goes to the middle.
    func show(_ r: CGRect, animated: Bool = false) {
        let top = waiting?.y ?? heading ?? self.top, h = seenHeight
        if h > 0, r.minY - 6 >= top, r.maxY + r.height * 0.6 <= top + h { return }
        go(to: r.midY - h / 2, animated: animated)
    }

    private static func seen(_ w: NSWindow?) -> Bool { w?.occlusionState.contains(.visible) == true }

    /// Where the view is, or will be once it stops.
    var goal: CGFloat { waiting?.y ?? heading ?? top }

    /// Moves as soon as the content is as tall as it will be; until then `moved` tries again.
    private func land() {
        guard let to = waiting, let v = view, let sv = v.enclosingScrollView, v.window != nil else { return }
        let clip = sv.contentView
        let target = min(max(0, to.y), max(0, v.full - clip.bounds.height))
        guard v.bounds.height >= min(v.full, target + clip.bounds.height) - 1 else { return }
        waiting = nil
        let at = v.convert(NSPoint(x: 0, y: target), to: clip)
        let origin = NSPoint(x: clip.bounds.minX, y: clip.isFlipped ? at.y : at.y - clip.bounds.height)
        // In a window nobody sees (covered, on another desktop) macOS holds an animation back, and it later puts the list where it was:
        // there the list goes straight to its place.
        if to.animated, Self.seen(sv.window), abs(clip.bounds.minY - origin.y) < 4000 {
            NSAnimationContext.runAnimationGroup { c in
                c.duration = 0.2; c.timingFunction = CAMediaTimingFunction(name: .easeOut)
                clip.animator().setBoundsOrigin(origin)
            }
            // An animation can be dropped (a covered window, content changing under it): the place asked for is reached anyway.
            asked &+= 1
            let mine = asked
            heading = target
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) { [weak self, weak sv] in
                guard let self, let sv, self.asked == mine else { return }
                self.heading = nil
                guard self.waiting == nil, abs(sv.contentView.bounds.minY - origin.y) > 1 else { return }
                NSAnimationContext.runAnimationGroup { $0.duration = 0; sv.contentView.animator().setBoundsOrigin(origin) }
                sv.contentView.scroll(to: origin); sv.reflectScrolledClipView(sv.contentView)
            }
        } else {
            asked &+= 1
            if heading != nil {
                // One still on its way would carry on past this place.
                heading = nil
                NSAnimationContext.runAnimationGroup { $0.duration = 0; clip.animator().setBoundsOrigin(origin) }
            }
            clip.scroll(to: origin)
        }
        sv.reflectScrolledClipView(clip)
    }
}

/// An empty view behind the content, as tall as it, that tells the grip where the scroll is.
struct GripAnchor: NSViewRepresentable {
    var grip: ScrollGrip
    var height: CGFloat
    func makeNSView(context: Context) -> GripView { let v = GripView(); v.grip = grip; grip.view = v; v.full = height; return v }
    func updateNSView(_ v: GripView, context: Context) {
        v.grip = grip; grip.view = v
        if v.full != height { v.full = height; v.soon() }
    }
}

final class GripView: NSView {
    weak var grip: ScrollGrip?
    var full: CGFloat = 0
    private var watching: NSObjectProtocol?
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let w = watching { NotificationCenter.default.removeObserver(w); watching = nil }
        guard window != nil, let clip = enclosingScrollView?.contentView else { return }
        clip.postsBoundsChangedNotifications = true
        clip.postsFrameChangedNotifications = true
        watching = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.grip?.moved() }
        }
        soon()
    }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); soon() }
    /// After this layout pass: the grip changes what is drawn.
    func soon() { DispatchQueue.main.async { [weak self] in self?.grip?.moved() } }
    deinit { if let w = watching { NotificationCenter.default.removeObserver(w) } }
}
