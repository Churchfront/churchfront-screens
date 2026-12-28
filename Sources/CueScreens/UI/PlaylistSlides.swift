import SwiftUI

/// A playlist's slides in one scroll, item after item, as a run sheet:
/// scroll down through the whole service instead of picking each item to see
/// its slides. Headers sit between the presentations; placeholders are left out.
/// Picking an item in the sidebar or the service timeline scrolls to it, and
/// the view follows the live slide.
struct PlaylistSlides: View {
    var playlistID: UUID
    @Bindable var ui = UIState.shared
    var store = Store.shared
    var live = Live.shared

    @State private var grip = ScrollGrip()
    /// How tall each item's opened settings turned out (a closed one is always the same).
    @State private var headers: [UUID: CGFloat] = [:]

    var body: some View {
        if let pl = store.playlist(playlistID) {
            GeometryReader { geo in
                let plan = PlaylistPlan(pl, width: geo.size.width, thumb: ui.thumbSize, headers: headers, store: store)
                ScrollView {
                    // Every height is known before drawing (PlaylistPlan), so nothing here is lazy or guessed: the items are
                    // all in place, and only the slides near the view are drawn.
                    PinnedLayout(size: CGSize(width: geo.size.width, height: max(plan.height, geo.size.height))) {
                        ForEach(plan.rows) { r in
                            row(pl, r, plan.fit)
                                .frame(width: geo.size.width, height: r.height, alignment: .topLeading)
                                .pinned(CGRect(x: 0, y: r.y, width: geo.size.width, height: r.height))
                        }
                        if pl.items.isEmpty {
                            Text("This playlist is empty. Drag presentations onto it from the Library.")
                                .font(Signal.bodySm).foregroundStyle(Signal.inkSubtle).padding(24)
                                .pinned(CGRect(x: 0, y: 0, width: geo.size.width, height: 120))
                        }
                    }
                    .background(alignment: .topLeading) { GripAnchor(grip: grip, height: max(plan.height, geo.size.height)) }
                }
                .onAppear {
                    // Opening the playlist, or back from the editor: the item just picked
                    // (a click that closed the editor used to land on the live slide
                    // instead), else the live slide when it's in this playlist, else where
                    // the operator was.
                    if let id = ui.playlistScroll, let r = plan.row(id) { grip.go(to: r.y) }
                    else if let c = liveCell(pl, plan) { grip.show(c) }
                    else if let i = ui.itemIndex, let r = plan.rows.first(where: { $0.item == i }) { grip.go(to: r.y) }
                    ui.playlistScroll = nil
                }
                .onChange(of: ui.playlistScrollTick) { _, tick in
                    guard let id = ui.playlistScroll else { return }
                    if let r = plan.row(id) { grip.go(to: r.y, animated: true) }
                    // Cleared only after this redraw: a list in another window is asked by the same request.
                    DispatchQueue.main.async { if ui.playlistScrollTick == tick { ui.playlistScroll = nil } }
                }
                .onChange(of: live.slide) { _, cue in
                    // Stepping through a song moves the view only when the live slide leaves it.
                    guard cue != nil, let c = liveCell(pl, plan) else { return }
                    grip.show(c)
                    LiveFollow.handled = cue
                }
                .onChange(of: PlanShape(plan, geo.size.width)) { old, new in
                    // Another slide size, width or opened settings: the same slides stay under the operator's eyes.
                    guard old.ids == new.ids, let at = old.plan.place(at: grip.goal), let r = plan.row(at.id) else { return }
                    grip.go(to: r.y + at.part * r.height)
                }
            }
        }
    }

    /// What the places depend on, to tell a change of size from a change of content.
    private struct PlanShape: Equatable {
        var plan: PlaylistPlan, width: CGFloat
        var ids: [UUID] { plan.rows.map(\.id) }
        init(_ plan: PlaylistPlan, _ width: CGFloat) { self.plan = plan; self.width = width }
        static func == (a: Self, b: Self) -> Bool { a.width == b.width && a.plan.fit == b.plan.fit && a.plan.rows == b.plan.rows }
    }

    /// The live slide's place, when it went live from this playlist.
    private func liveCell(_ pl: Playlist, _ plan: PlaylistPlan) -> CGRect? {
        guard let cue = live.slide, cue.playlistID == pl.id, let i = cue.itemIndex, pl.items.indices.contains(i),
              case .presentation(let id) = pl.items[i].kind, id == cue.presentationID else { return nil }
        return plan.cell(item: i, slide: cue.index)
    }

    /// The part of an item's slides worth drawing.
    private func shown(_ r: PlaylistPlan.Row, _ fit: SlideFit) -> Range<Int> {
        let top = r.y + r.header
        return fit.rows(touching: grip.near.lowerBound - top, grip.near.upperBound - top, of: r.slides)
    }

    @ViewBuilder private func row(_ pl: Playlist, _ r: PlaylistPlan.Row, _ fit: SlideFit) -> some View {
        let item = pl.items[r.item]
        switch item.kind {
        case .presentation(let pid):
            SlideGrid(presentationID: pid, playlistID: pl.id, item: r.item, fit: fit, shown: shown(r, fit),
                      headerHeight: { h in if headers[item.id] != h { headers[item.id] = h } })
        case .header(let name):
            Text(name).font(Signal.sans(13, .bold))
                .foregroundStyle(item.color?.textOn ?? Signal.inkMuted)
                .lineLimit(1).padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: PlaylistPlan.name, maxHeight: PlaylistPlan.name, alignment: .leading)
                .background(item.color?.color ?? Signal.surfaceHeader)
        case .placeholder:
            EmptyView()
        case .media(let m):
            HStack(spacing: 8) {
                Image(systemName: m.kind == .audio ? "waveform" : "film").foregroundStyle(Signal.inkMuted)
                Text(m.name).font(Signal.sans(13, .semibold))
                Spacer()
                PillButton(title: "Play", quiet: true, height: 24) { live.perform(.playMedia(m)) }
            }
            .lineLimit(1).padding(.horizontal, 14).frame(height: PlaylistPlan.media)
            .overlay(alignment: .bottom) { Hairline() }
        }
    }
}

extension PlaylistItem {
    var isPlaceholder: Bool { if case .placeholder = kind { return true } else { return false } }
    var isHeader: Bool { if case .header = kind { return true } else { return false } }
}
