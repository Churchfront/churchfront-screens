import Foundation
import Network

/// Who may control Churchfront Screens over the network (RossTalk, TCP, UDP, OSC, HTTP and Sync).
///
/// This Mac (loopback) is always allowed, so Companion or a Stream Deck on the same Mac keeps working.
/// Other computers are refused unless "Accept control from other computers" is on in Setup, and then
/// only the addresses listed there (an empty list is any address on the network). The listeners ask
/// before they read a byte, so a refused computer never reaches a command.
enum NetAccess {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var remoteAllowed = false
    nonisolated(unsafe) private static var hosts: Set<String> = []

    /// Called whenever the control settings are applied.
    static func update(_ c: ControlSettings) {
        let list = Set(c.allowedHosts.map(normal).filter { !$0.isEmpty })
        lock.lock(); remoteAllowed = c.allowRemoteControl; hosts = list; lock.unlock()
    }

    static func allows(_ endpoint: NWEndpoint) -> Bool {
        guard case .hostPort(let host, _) = endpoint else { return false }
        return allows(host: "\(host)")
    }

    static func allows(host raw: String) -> Bool {
        let h = normal(raw)
        if isLoopback(h) { return true }
        lock.lock(); defer { lock.unlock() }
        guard remoteAllowed else { return false }
        return hosts.isEmpty || hosts.contains(h)
    }

    static func isLoopback(_ raw: String) -> Bool {
        let h = normal(raw)
        return h == "::1" || h.hasPrefix("127.") || h == "localhost"
    }

    /// "::ffff:192.168.1.20%en0" and " 192.168.1.20 " are both 192.168.1.20.
    static func normal(_ raw: String) -> String {
        var h = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let pct = h.firstIndex(of: "%") { h = String(h[..<pct]) }
        if h.hasPrefix("[") && h.hasSuffix("]") { h = String(h.dropFirst().dropLast()) }
        if h.hasPrefix("::ffff:"), h.dropFirst(7).contains(".") { h = String(h.dropFirst(7)) }
        return h
    }
}
