import AppKit
import CoreVideo
import WebKit

/// A web page as a live source: a hidden browser renders the page and its newest picture is kept as a
/// pixel buffer, so a website in a shape's box works like a camera or a window. The page is snapshotted
/// about once a second, which is enough for a schedule, a countdown or a sermon-notes page. Held by
/// `FillFeeds` while anything shows it.
@MainActor
final class WebFeed {
    static let size = CGSize(width: 1280, height: 720)

    private let url: URL
    private let web: WKWebView
    private var window: NSWindow?
    private var timer: Timer?
    private nonisolated let lock = NSLock()
    private nonisolated(unsafe) var last: CVPixelBuffer?

    init(url: URL) {
        self.url = url
        web = WKWebView(frame: CGRect(origin: .zero, size: Self.size), configuration: WKWebViewConfiguration())
        web.setValue(false, forKey: "drawsBackground")
    }

    func start() {
        // A window far off every screen: WebKit draws only what is in a window.
        let w = NSWindow(contentRect: CGRect(origin: CGPoint(x: -30_000, y: -30_000), size: Self.size),
                         styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = web
        w.orderBack(nil)
        window = w
        web.load(URLRequest(url: url))
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.snapshot() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        web.stopLoading()
        window?.close()
        window = nil
        lock.lock(); last = nil; lock.unlock()
    }

    /// The newest picture, safe to read from any thread.
    nonisolated func frame() -> CVPixelBuffer? {
        lock.lock(); defer { lock.unlock() }
        return last
    }

    private func snapshot() {
        guard window != nil else { return }
        let config = WKSnapshotConfiguration()
        config.rect = CGRect(origin: .zero, size: Self.size)
        web.takeSnapshot(with: config) { [weak self] image, _ in
            guard let image, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let pb = Self.pixelBuffer(from: cg) else { return }
            self?.lock.lock()
            self?.last = pb
            self?.lock.unlock()
        }
    }

    /// The picture as an IOSurface-backed BGRA buffer, the form the feed views draw.
    private static func pixelBuffer(from cg: CGImage) -> CVPixelBuffer? {
        let w = Int(size.width), h = Int(size.height)
        let attrs: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
                                      kCVPixelBufferCGImageCompatibilityKey: true]
        var pb: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb) == kCVReturnSuccess,
              let buffer = pb else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return buffer
    }
}

/// Website addresses in the library: what a Settings address becomes, and the name shown for it.
enum WebAddress {
    /// "https://host/path" from what was typed; plain addresses get https. Nil when it isn't a web address.
    static func normalized(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.contains("://") { s = "https://" + s }
        guard let c = URLComponents(string: s), let scheme = c.scheme?.lowercased(),
              scheme == "https" || scheme == "http", let host = c.host, !host.isEmpty else { return nil }
        return c.url?.absoluteString
    }

    /// The name a website shows under: its host, without "www.".
    static func name(of path: String) -> String {
        guard let host = URL(string: path)?.host else { return path }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}
