import Foundation

/// The connector for AI apps other than the Claude app. It is the same MCP server
/// (`cuescreens-mcp`); the Claude app installs it from the .mcpb, other apps need a program
/// at a path to start. The app can be moved, and macOS may run a downloaded copy from a
/// random folder, so the path given out is a copy in the user's Library, which the app keeps
/// up to date once it is there. Not in Application Support: some apps split a command at spaces.
enum AgentConnector {
    static let serverName = "churchfront-screens"

    static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/CueScreens")
    }
    static var program: URL { program(in: folder) }
    static func program(in folder: URL) -> URL { folder.appendingPathComponent("cuescreens-mcp") }

    /// Puts the connector from `package` (the .mcpb, a zip) in `folder`. A newer one already there, from a newer
    /// copy of the app, stays. The program is swapped by renaming, so one that is running isn't disturbed.
    static func install(from package: URL, to folder: URL = folder) throws {
        let fm = FileManager.default
        let tmp = try ImageImport.unzip(package)
        defer { try? fm.removeItem(at: tmp) }
        let program = program(in: folder), manifest = folder.appendingPathComponent("manifest.json")
        let newProgram = tmp.appendingPathComponent("server/cuescreens-mcp"), newManifest = tmp.appendingPathComponent("manifest.json")
        if fm.isExecutableFile(atPath: program.path), let have = version(manifest), let new = version(newManifest),
           have.compare(new, options: .numeric) == .orderedDescending { return }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        // The tool list it answers with while the app is closed and nothing is saved yet: it reads it beside itself.
        if let catalog = try? Data(contentsOf: tmp.appendingPathComponent("server/catalog.json")) {
            try catalog.write(to: folder.appendingPathComponent("catalog.json"), options: .atomic)
        }
        try Data(contentsOf: newManifest).write(to: manifest, options: .atomic)
        let data = try Data(contentsOf: newProgram)
        if fm.isExecutableFile(atPath: program.path), (try? Data(contentsOf: program)) == data { return }
        let staged = folder.appendingPathComponent("cuescreens-mcp.new")
        try data.write(to: staged)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: staged.path)
        guard rename(staged.path, program.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    /// At launch: after an app update the copy other apps start is updated too. Only where one was put.
    @MainActor static func refresh() {
        guard let package = Connector.connectorFile, FileManager.default.fileExists(atPath: program.path) else { return }
        Task.detached(priority: .utility) { try? install(from: package) }
    }

    private static func version(_ manifest: URL) -> String? {
        (try? Data(contentsOf: manifest)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["version"] as? String
    }

    // MARK: What to give each app

    /// The desktop apps that can start a program on this Mac, by their public docs:
    /// code.claude.com/docs/en/mcp (the command below), docs.grok.com/build/agents-window/mcp (Cursor's docs lead there), learn.chatgpt.com/docs/extend/mcp and
    /// antigravity.google/docs/mcp. The Gemini app takes only web addresses (support.google.com/gemini/answer/17209137).
    enum Client: String, CaseIterable, Identifiable {
        case cursor = "Cursor / Grok", chatGPT = "ChatGPT", gemini = "Gemini, with Antigravity"
        var id: String { rawValue }

        var steps: String {
            switch self {
            case .cursor: "Cursor shows the connector for you to review. Choose Install."
            case .chatGPT: "In the ChatGPT app on this Mac: Settings, MCP servers, Add server. Name it \(serverName), choose STDIO and paste the command. Save, then choose Restart."
            case .gemini: "The Gemini app can't run apps on this Mac, but Google's Antigravity app can. In Antigravity: Plugins, Installed, MCP Servers, Copy Config File Path. Open that file, paste the setup and save. If it already lists servers, add only the \"\(serverName)\" part."
            }
        }

        var button: String {
            switch self {
            case .cursor: "Add to Cursor"
            case .chatGPT: "Copy the command"
            case .gemini: "Copy the setup"
            }
        }

        /// What the button copies; nil for the app that takes a link.
        func setup(program: String = AgentConnector.program.path) -> String? {
            switch self {
            case .cursor: nil
            case .chatGPT: program
            case .gemini: mcpSettings(program)
            }
        }
    }

    /// The MCP setup itself, to copy into any other app: as a command, and as the settings most apps take.
    enum Manual: String, CaseIterable, Identifiable {
        case command = "Terminal command, for Claude Code", settings = "MCP settings, for any other app"
        var id: String { rawValue }

        func text(program: String = AgentConnector.program.path) -> String {
            switch self {
            case .command: "claude mcp add --scope user \(serverName) -- \(shellQuoted(program))"
            case .settings: mcpSettings(program)
            }
        }
    }

    private static func mcpSettings(_ program: String) -> String { json(["mcpServers": [serverName: ["command": program]]], pretty: true) }

    private static func shellQuoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// Opens Cursor on its own install page for the connector: the server's settings as JSON, in base64.
    static func cursorLink(program: String = program.path) -> URL? {
        let config = Data(json(["type": "stdio", "command": program], pretty: false).utf8).base64EncodedString()
        return config.addingPercentEncoding(withAllowedCharacters: .alphanumerics)
            .flatMap { URL(string: "cursor://anysphere.cursor-deeplink/mcp/install?name=\(serverName)&config=\($0)") }
    }

    private static func json(_ o: [String: Any], pretty: Bool) -> String {
        let options: JSONSerialization.WritingOptions = pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
        return (try? JSONSerialization.data(withJSONObject: o, options: options)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

/// The AI app whose request is running, for the questions, the log and the Changes list.
enum AgentCaller {
    @TaskLocal static var name = "Claude"

    /// A name to show from what the app calls itself in MCP. The app chooses it, so it is kept to one short line.
    /// Connectors from before this was sent only served Claude.
    static func display(_ raw: String?) -> String {
        guard let raw else { return "Claude" }
        let line = raw.components(separatedBy: .controlCharacters).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        let l = line.lowercased()
        if l.isEmpty { return "An AI app" }
        if l.contains("claude-code") || l.contains("claude code") { return "Claude Code" }
        if l.hasPrefix("claude") { return "Claude" }
        if l.hasPrefix("codex") || l.hasPrefix("chatgpt") { return "ChatGPT" }      // ChatGPT runs MCP servers through Codex
        for known in ["Cursor", "Grok", "Antigravity", "Gemini"] where l.hasPrefix(known.lowercased()) { return known }
        return String(line.prefix(40))
    }
}
