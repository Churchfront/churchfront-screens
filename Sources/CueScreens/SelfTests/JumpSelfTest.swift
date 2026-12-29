// Far jumps in a playlist's slides, which could stop the app for good. Debug builds only.
#if DEBUG
import AppKit
import SwiftUI

/// CUESCREENS_JUMPTEST=<out.json> on an empty test library: a long playlist (songs, a 17 slide scripture, headers, empty
/// places), far jumps at the pace of a hurried operator, size and width changes in between. A second thread measures how long
/// the app ever stops answering; the window's own picture says whether the live slide is in view.
@MainActor
enum JumpSelfTest {
    /// Longest time the main thread didn't answer.
    final class Pulse: @unchecked Sendable {
        private let lock = NSLock(); private var worst = 0.0, lately = 0.0, on = true, held = false
        var longest: Double { lock.lock(); defer { lock.unlock() }; return worst }
        func reset() { lock.lock(); worst = 0; lately = 0; lock.unlock() }
        /// The longest since this was last asked.
        func take() -> Double { lock.lock(); defer { lock.unlock() }; let l = lately; lately = 0; return l }
        /// Around work of the test's own (reading the picture), which isn't the app's.
        func hold(_ h: Bool) { lock.lock(); held = h; lock.unlock() }
        func stop() { lock.lock(); on = false; lock.unlock() }
        func start(givingUpAfter limit: Double, _ stuck: @escaping @Sendable () -> Void) {
            Thread.detachNewThread { [self] in
                while true {
                    lock.lock(); let go = on, was = held; lock.unlock()
                    guard go else { return }
                    let t = CFAbsoluteTimeGetCurrent(), sem = DispatchSemaphore(value: 0)
                    DispatchQueue.main.async { sem.signal() }
                    if sem.wait(timeout: .now() + limit) == .timedOut { stuck(); return }
                    let d = CFAbsoluteTimeGetCurrent() - t
                    lock.lock(); if !held && !was { worst = max(worst, d); lately = max(lately, d) }; lock.unlock()
                    usleep(4_000)
                }
            }
        }
    }

    static func runIfAsked() {
        guard let out = ProcessInfo.processInfo.environment["CUESCREENS_JUMPTEST"] else { return }
        Task { @MainActor in await run(URL(fileURLWithPath: out)) }
    }

    static func library(_ songs: [Int]) -> Playlist {
        let store = Store.shared
        var items: [PlaylistItem] = []
        for (i, n) in songs.enumerated() {
            let p = Presentation(name: "Song \(i + 1)", kind: i % 5 == 3 ? .message : .song,
                                 groups: stride(from: 0, to: n, by: 4).map { a in
                SlideGroup(name: "Verse \(a / 4 + 1)", color: RGBA(r: 0.2, g: 0.4, b: 0.8), slides: (a..<min(n, a + 4)).map { .text("Song \(i + 1)\nslide \($0 + 1)") })
            })
            store.update(p)
            if i % 3 == 0 { items.append(PlaylistItem(kind: .header("Part \(i / 3 + 1)"))) }
            if i % 4 == 2 { items.append(PlaylistItem(kind: .placeholder("Open"))) }
            items.append(PlaylistItem(kind: .presentation(p.id)))
        }
        let pl = Playlist(name: "Jump test", items: items)
        store.editShow { $0.playlists.append(pl) }
        return pl
    }

    static func run(_ out: URL) async {
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
        await wait(0.6)
        let live = Live.shared, ui = UIState.shared
        let counts = [6, 16, 5, 17, 4, 9, 3, 12, 40, 7, 2, 16]
        let pl = library(counts)
        let songs = pl.items.indices.filter { if case .presentation = pl.items[$0].kind { return true } else { return false } }
        ui.presentationID = nil; ui.playlistID = pl.id; ui.thumbSize = 220
        let w = NSWindow(contentRect: NSRect(x: -9000, y: -9000, width: 1000, height: 620), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: PlaylistSlides(playlistID: pl.id).preferredColorScheme(.dark))
        w.contentView = host
        w.orderBack(nil)
        var r: [String: Any] = [:]
        let pulse = Pulse()
        let done = out
        pulse.start(givingUpAfter: 20) {
            try? Data(#"{"passed": false, "froze": true}"#.utf8).write(to: done); exit(3)
        }
        await wait(1)
        /// The live cell's red outline (the only strong red there is) in the window's own picture.
        func seen() -> Bool {
            pulse.hold(true); defer { DispatchQueue.main.async { pulse.hold(false) } }
            guard let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return false }
            v.cacheDisplay(in: v.bounds, to: rep)
            guard let d = rep.bitmapData else { return false }
            let row = rep.bytesPerRow, px = rep.bitsPerPixel / 8
            var hits = 0
            for y in stride(from: 0, to: rep.pixelsHigh, by: 2) { for x in stride(from: 0, to: rep.pixelsWide, by: 2) {
                let p = d + y * row + x * px
                if p[0] > 170 && p[1] < 115 && p[2] < 115 { hits += 1 }
            } }
            return hits > 40
        }
        func save(_ name: String) {
            guard let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: out.deletingLastPathComponent().appendingPathComponent("jump-\(name).png"))
        }
        func fire(_ item: Int, _ slide: Int) { live.perform(.triggerPlaylistItem(playlist: pl.id, item: songs[item], slide: slide), source: "test") }

        // 1. Far jumps, each left to settle.
        pulse.reset()
        var hidden: [String] = [], jumps = 0
        for (a, b) in [(11, 12), (0, 0), (8, 38), (1, 15), (11, 15), (0, 5), (7, 2), (3, 16), (8, 0), (0, 1), (10, 1), (2, 4)] {
            fire(a, b); jumps += 1; await wait(0.6)
            if !seen() { hidden.append("\(a):\(b)"); save("hidden-\(a)-\(b)") }
        }
        r["settled"] = ["jumps": jumps, "hidden": hidden, "longest": pulse.longest] as [String: Any]

        // 2. Jumps faster than the view can settle, then one at rest.
        pulse.reset()
        var rng = SystemRandomNumberGenerator(), rushedHidden = 0
        for round in 0..<6 {
            for _ in 0..<12 { let a = Int.random(in: 0..<songs.count, using: &rng); fire(a, Int.random(in: 0..<counts[a], using: &rng)); await wait([0.03, 0.08, 0.15].randomElement()!) }
            fire(round % 2 == 0 ? 11 : 0, 1); await wait(0.7)
            if !seen() { rushedHidden += 1; save("fast-\(round)") }
        }
        r["rushed"] = ["jumps": 78, "hidden": rushedHidden, "longest": pulse.longest] as [String: Any]

        // 3. Slide size, window width, opened settings and picks in the sidebar, while slides change.
        pulse.reset()
        var changedHidden = 0
        for (i, size) in [140.0, 420, 260, 180, 330, 220].enumerated() {
            ui.thumbSize = size
            w.setContentSize(NSSize(width: 700 + Double(i % 3) * 260, height: 620))
            if case .presentation(let id) = pl.items[songs[i]].kind { if i % 2 == 0 { ui.openSettings.insert(id) } else { ui.openSettings.remove(id) } }
            ui.playlistScroll = pl.items[songs[(i * 5) % songs.count]].id
            await wait(0.15)
            fire(i % 2 == 0 ? 11 : 0, 2); await wait(0.7)
            if !seen() { changedHidden += 1; save("size-\(i)") }
        }
        r["changed"] = ["hidden": changedHidden, "longest": pulse.longest] as [String: Any]

        // 4. A pick in the sidebar puts that item at the top; Next goes on from there without jumping back.
        ui.thumbSize = 220; ui.openSettings = []; w.setContentSize(NSSize(width: 1000, height: 620)); await wait(0.4)
        func y(_ host: NSView? = nil) -> Double { func f(_ v: NSView) -> NSScrollView? { if let s = v as? NSScrollView { return s }; for c in v.subviews { if let s = f(c) { return s } }; return nil }
            return Double(f(host ?? w.contentView!)?.contentView.bounds.minY ?? -1) }
        // The same playlist can be open in two windows: both go to the item.
        let w2 = NSWindow(contentRect: NSRect(x: -9000, y: -9000, width: 900, height: 620), styleMask: [.borderless], backing: .buffered, defer: false)
        w2.isReleasedWhenClosed = false
        let host2 = NSHostingView(rootView: PlaylistSlides(playlistID: pl.id).preferredColorScheme(.dark))
        w2.contentView = host2; w2.orderBack(nil); await wait(0.3)
        ui.playlistScroll = pl.items[songs[5]].id; await wait(0.3); _ = seen(); await wait(0.5)      // an unseen window animates once it is drawn
        let picked = y(), other = y(host2); save("picked"); w2.close()
        ui.playlistScroll = pl.items[songs[5]].id; await wait(0.6)
        let again = y()
        fire(5, 0); await wait(0.5)
        var ys = [y()]
        for _ in 0..<14 { live.perform(.next, source: "test"); await wait(0.35); ys.append(y()) }
        let back = zip(ys, ys.dropFirst()).filter { $1 < $0 - 1 }.count
        r["steps"] = ["picked": picked, "other": other, "left": ui.playlistScroll != nil, "again": again, "y": ys, "wentBack": back, "inView": seen()] as [String: Any]
        save("end")
        pulse.stop()
        let longest = max((r["settled"] as! [String: Any])["longest"] as! Double, (r["rushed"] as! [String: Any])["longest"] as! Double, (r["changed"] as! [String: Any])["longest"] as! Double)
        r["longest"] = longest
        r["passed"] = hidden.isEmpty && rushedHidden == 0 && changedHidden == 0 && back == 0 && picked > 100 && other > 100 && ui.playlistScroll == nil && abs(picked - again) < 1 && longest < 1
        if let j = try? JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys]) { try? j.write(to: out) }
        w.close()
        NSApp.terminate(nil)
    }
}
#endif
