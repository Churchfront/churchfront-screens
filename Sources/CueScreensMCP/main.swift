// cuescreens-mcp: the Claude connector for Churchfront Screens (named "churchfront-screens" in Claude).
//
// The Claude app starts this over stdio (MCP, newline-delimited JSON-RPC 2.0).
// It forwards every tool call to the running app through the local bridge
// described in ~/Library/Application Support/CueScreens/bridge.json. It holds no
// tools of its own: the list comes from the app.
//
// Listing tools never opens the app. The Claude app starts this connector at
// launch and for every new chat or session, so opening the app here made it
// appear on its own. The list comes from the running app (saved each time), or
// from the copy saved the last time the app answered. Only a tool call opens the
// app, and so does the very first list on a Mac that has never saved one.
//
// Testing: CUESCREENS_BRIDGE=/path/bridge.json points it at a test bridge, keeps
// the saved list beside that file, and never opens the app.
import Foundation
import AppKit

let supportedVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
let bundleID = "com.churchfront.cuescreens"
let env = ProcessInfo.processInfo.environment

func log(_ s: String) { FileHandle.standardError.write(Data("cuescreens-mcp: \(s)\n".utf8)) }

func send(_ obj: [String: Any]) {
    guard var d = try? JSONSerialization.data(withJSONObject: obj) else { return }
    d.append(0x0A)
    FileHandle.standardOutput.write(d)
}

func reply(_ id: Any, _ result: [String: Any]) { send(["jsonrpc": "2.0", "id": id, "result": result]) }
func fail(_ id: Any, _ code: Int, _ message: String) {
    send(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
}

// MARK: Where things are

let supportDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("CueScreens", isDirectory: true)

/// A test bridge: never opens or talks to the operator's copy of the app.
let testBridge: URL? = {
    guard let b = env["CUESCREENS_BRIDGE"], !b.isEmpty else { return nil }
    return URL(fileURLWithPath: (b as NSString).expandingTildeInPath)
}()
let bridgeFile = testBridge ?? supportDir.appendingPathComponent("bridge.json")
let toolCache = (testBridge?.deletingLastPathComponent() ?? supportDir).appendingPathComponent("connector-tools.json")

// MARK: The bridge

struct Bridge {
    var port: UInt16
    var token: String

    static func read() -> Bridge? {
        guard let d = try? Data(contentsOf: bridgeFile),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let p = o["port"] as? Int, let t = o["token"] as? String else { return nil }
        if let pid = o["pid"] as? Int32, kill(pid, 0) != 0 { return nil }   // left over from a closed app
        return Bridge(port: UInt16(p), token: t)
    }

    /// The running app's bridge, without opening anything.
    static func running() -> Bridge? {
        if let b = read(), b.ping() { return b }
        return nil
    }

    /// The bridge, opening the app and waiting for it when needed.
    static func connect() -> Bridge? {
        if let b = running() { return b }
        if testBridge != nil { log("test bridge not running; not opening the app"); return nil }
        log("opening Churchfront Screens")
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = false
            let sem = DispatchSemaphore(value: 0)
            NSWorkspace.shared.openApplication(at: url, configuration: cfg) { _, _ in sem.signal() }
            _ = sem.wait(timeout: .now() + 10)
        } else {
            log("Churchfront Screens is not installed")
            return nil
        }
        for _ in 0..<40 {
            if let b = running() { return b }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return nil
    }

    func ping() -> Bool { (try? request(["op": "list"])) != nil }

    /// One request, one reply line, over a fresh loopback connection.
    func request(_ body: [String: Any], timeout: Int = 600) throws -> [String: Any] {
        var msg = body
        msg["token"] = token
        var data = try JSONSerialization.data(withJSONObject: msg)
        data.append(0x0A)

        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw NSError(domain: "bridge", code: 1) }
        defer { close(fd) }
        var tv = timeval(tv_sec: timeout, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard ok == 0 else { throw NSError(domain: "bridge", code: 2) }
        _ = data.withUnsafeBytes { write(fd, $0.baseAddress, data.count) }

        var out = Data()
        var buf = [UInt8](repeating: 0, count: 65536)
        while !out.contains(0x0A) {
            let n = Darwin.read(fd, &buf, buf.count)
            if n <= 0 { break }
            out.append(contentsOf: buf[0..<n])
        }
        guard let nl = out.firstIndex(of: 0x0A),
              let obj = try JSONSerialization.jsonObject(with: out[..<nl]) as? [String: Any] else {
            throw NSError(domain: "bridge", code: 3)
        }
        if let e = obj["error"] as? String { throw NSError(domain: "bridge", code: 4, userInfo: [NSLocalizedDescriptionKey: e]) }
        return obj
    }
}

var bridge: Bridge?
func live(open: Bool) -> Bridge? {
    if let b = bridge, b.ping() { return b }
    bridge = open ? Bridge.connect() : Bridge.running()
    return bridge
}

/// The tool list and instructions: from the running app (saved for next time), else the saved copy,
/// else (first list ever on this Mac) from the app, opened for it.
func toolList() -> [String: Any]? {
    func fetch(_ b: Bridge) -> [String: Any]? {
        guard let list = try? b.request(["op": "list"]), let tools = list["tools"] as? [[String: Any]] else { return nil }
        var saved: [String: Any] = ["tools": tools]
        if let ins = list["instructions"] as? String { saved["instructions"] = ins }
        if let d = try? JSONSerialization.data(withJSONObject: saved) {
            try? FileManager.default.createDirectory(at: toolCache.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? d.write(to: toolCache, options: .atomic)
        }
        return saved
    }
    if let b = live(open: false), let l = fetch(b) { return l }
    if let d = try? Data(contentsOf: toolCache),
       let l = try? JSONSerialization.jsonObject(with: d) as? [String: Any], l["tools"] is [[String: Any]] { return l }
    if let b = live(open: true) { return fetch(b) }
    return nil
}

let unavailable = testBridge != nil
    ? "The test bridge is not running (\(bridgeFile.path))."
    : "Churchfront Screens is not running and could not be opened on this Mac. Open Churchfront Screens, then try again."

// MARK: The loop

while let line = readLine(strippingNewline: true) {
    guard !line.isEmpty, let msg = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
    let method = msg["method"] as? String ?? ""
    guard let id = msg["id"] else { continue }            // notifications need no reply
    let params = msg["params"] as? [String: Any] ?? [:]

    switch method {
    case "initialize":
        let asked = params["protocolVersion"] as? String ?? supportedVersions[1]
        let version = supportedVersions.contains(asked) ? asked : supportedVersions[1]
        var result: [String: Any] = [
            "protocolVersion": version,
            "capabilities": ["tools": ["listChanged": false]],
            "serverInfo": ["name": "churchfront-screens", "version": "0.1.0"],
        ]
        if let ins = toolList()?["instructions"] as? String { result["instructions"] = ins }
        reply(id, result)
    case "ping":
        reply(id, [:])
    case "tools/list":
        reply(id, ["tools": toolList()?["tools"] as? [[String: Any]] ?? []])
    case "tools/call":
        let name = params["name"] as? String ?? ""
        let args = params["arguments"] as? [String: Any] ?? [:]
        guard let b = live(open: true) else {
            reply(id, ["content": [["type": "text", "text": unavailable]], "isError": true]); continue
        }
        do {
            let r = try b.request(["op": "call", "name": name, "input": args])
            reply(id, ["content": [["type": "text", "text": r["text"] as? String ?? ""]], "isError": r["isError"] as? Bool ?? false])
        } catch {
            reply(id, ["content": [["type": "text", "text": "Churchfront Screens did not answer: \(error.localizedDescription)"]], "isError": true])
        }
    case "resources/list": reply(id, ["resources": []])
    case "prompts/list": reply(id, ["prompts": []])
    default:
        fail(id, -32601, "Method not found: \(method)")
    }
}
