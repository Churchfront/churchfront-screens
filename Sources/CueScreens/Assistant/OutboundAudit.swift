import Foundation

/// Every place the library's macros and slide actions send to: HTTP addresses and TCP, UDP and OSC host:ports.
/// Used to ask the operator before Claude adds a new one (AssistantTools.run).
enum OutboundAudit {
    @MainActor
    static func destinations(_ store: Store) -> Set<String> {
        var found = Set<String>()
        let enc = JSONEncoder()
        var roots: [Any] = []
        if let d = try? enc.encode(store.show), let o = try? JSONSerialization.jsonObject(with: d) { roots.append(o) }
        if let d = try? enc.encode(store.presentations), let o = try? JSONSerialization.jsonObject(with: d) { roots.append(o) }
        func walk(_ v: Any) {
            if let d = v as? [String: Any] {
                for (k, x) in d {
                    if let a = x as? [String: Any] {
                        switch k {
                        case "http": found.insert((a["url"] as? String ?? "").trimmingCharacters(in: .whitespaces))
                        case "sendTCP", "sendUDP", "sendOSC":
                            let kind = k.dropFirst(4).uppercased()
                            found.insert("\(kind) \(a["host"] as? String ?? ""):\(a["port"] as? Int ?? 0)")
                        default: break
                        }
                    }
                    walk(x)
                }
            } else if let a = v as? [Any] {
                for x in a { walk(x) }
            }
        }
        roots.forEach(walk)
        found.remove("")
        return found
    }
}
