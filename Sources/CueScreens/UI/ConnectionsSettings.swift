import SwiftUI
import AppKit

/// Settings, Connections. Claude works in CueScreens from the Claude app through the
/// connector (there is no chat inside CueScreens any more), and so can other desktop AI apps, over MCP. Two optional keys: OpenAI for
/// generated graphics, and Claude for making slides from a song's audio.
struct ConnectionsSettings: View {
    @State private var connectorNote: String?
    @State private var claudeKey = Keychain.get(Keychain.anthropic) != nil
    @State private var advanced = false
    @State private var model = AssistantPrefs.claudeModel
    @State private var saved = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Connector") {
                    Badge(text: Connector.claudeAppReady ? "Added" : "Not added", tone: Connector.claudeAppReady ? .success : .warning, dot: true)
                }
                HStack {
                    PillButton(title: "Add to Claude", height: Signal.controlMD) { addToClaude() }
                    Button("Show the file") { revealConnector() }.buttonStyle(.link)
                }
                if let n = connectorNote { Text(n).font(.caption).foregroundStyle(.secondary) }
                Text("Run Churchfront Screens from the Claude app on your own Claude account. Claude opens an install window; choose Install. Then ask Claude things like \"build Sunday's service\" and it works in Churchfront Screens. When Claude wants to delete something, Churchfront Screens asks you first.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("Claude") }

            Section { OtherAgents() } header: { Text("Other AI apps") }

            Section { ManualSetup() } header: { Text("Set it up yourself (MCP)") }

            Section {
                OpenAIKeyCard()
            } header: { Text("Graphics, with an OpenAI API key") }

            Section {
                if claudeKey {
                    LabeledContent("Claude API key") { Badge(text: "Connected", tone: .success, dot: true) }
                    Button("Remove key") { Keychain.set(Keychain.anthropic, ""); claudeKey = false }
                } else {
                    ClaudeKeyCard { claudeKey = true }
                }
                Text("Optional. When Churchfront Tracks plays a song Churchfront Screens doesn't have, Churchfront Screens can write its slides from the song's audio. That uses a Claude API key, billed to the church's Anthropic account.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("Slides from audio") }

            Section {
                DisclosureGroup("Advanced: Claude model", isExpanded: $advanced) {
                    TextField("Claude model, for slides from audio", text: $model)
                    HStack {
                        Button("Save") {
                            AssistantPrefs.claudeModel = model.trimmingCharacters(in: .whitespaces)
                            saved = true
                        }
                        if saved { Text("Saved").foregroundStyle(.secondary) }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func addToClaude() {
        guard let file = Connector.connectorFile else { connectorNote = "The connector file is missing from this copy of the app."; return }
        guard let claude = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") else {
            connectorNote = "The Claude app isn't installed. Get it at claude.com/download, then try again."
            return
        }
        NSWorkspace.shared.open([file], withApplicationAt: claude, configuration: NSWorkspace.OpenConfiguration())
        connectorNote = "Claude is showing the install window. Choose Install."
    }

    private func revealConnector() {
        if let f = Connector.connectorFile { NSWorkspace.shared.activateFileViewerSelecting([f]) }
    }
}

/// Setting up the connector in the other desktop AI apps people use: a button each.
struct OtherAgents: View {
    @State private var note: (client: AgentConnector.Client, ok: Bool, message: String)?

    var body: some View {
        ForEach(AgentConnector.Client.allCases) { c in
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(c.rawValue)
                    Spacer()
                    PillButton(title: c.button, height: Signal.controlMD) { add(c) }
                }
                Text(c.steps).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let n = note, n.client == c {
                    Text(n.message).font(.caption).foregroundStyle(n.ok ? Signal.success : Signal.warning)
                }
            }
        }
        Text("These apps get the same tools as Claude: they can change the show and run the screens. Deleting, starting a stream and sending to a new device or web address still ask you here first. It works with the apps on this Mac, not with their websites or phone apps.")
            .font(.caption).foregroundStyle(.secondary)
    }

    private func add(_ c: AgentConnector.Client) {
        if let problem = Self.prepare() { note = (c, false, problem); return }
        if let text = c.setup() {
            Self.copy(text)
            note = (c, true, "Copied.")
        } else if let link = AgentConnector.cursorLink(), NSWorkspace.shared.urlForApplication(toOpen: link) != nil {
            NSWorkspace.shared.open(link)
            note = (c, true, "Cursor is showing the connector. Choose Install.")
        } else {
            note = (c, false, "Cursor isn't installed on this Mac.")
        }
    }

    /// Every setup names the connector's path, so it has to be there before the setup is used. Returns what went wrong.
    static func prepare() -> String? {
        guard let package = Connector.connectorFile else { return "The connector file is missing from this copy of the app." }
        do { try AgentConnector.install(from: package); return nil }
        catch { return "Couldn't put the connector in place: \(error.localizedDescription)" }
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// The MCP setup in plain view, to copy into an app that has no button of its own.
struct ManualSetup: View {
    @State private var note: (item: AgentConnector.Manual, ok: Bool, message: String)?

    var body: some View {
        ForEach(AgentConnector.Manual.allCases) { m in
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(m.rawValue)
                    Spacer()
                    PillButton(title: "Copy", height: Signal.controlMD) {
                        if let problem = OtherAgents.prepare() { note = (m, false, problem); return }
                        OtherAgents.copy(m.text())
                        note = (m, true, "Copied.")
                    }
                }
                Text(m.text())
                    .font(Signal.mono(11)).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                    .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(Signal.surfaceRaised))
                    .overlay(RoundedRectangle(cornerRadius: Signal.rSM).stroke(Signal.line))
                if let n = note, n.item == m {
                    Text(n.message).font(.caption).foregroundStyle(n.ok ? Signal.success : Signal.warning)
                }
            }
        }
        Text("Any app on this Mac that supports MCP can connect. If it asks for the parts instead: the type is stdio (a local command) and the command is the path in quotes above, with no arguments.")
            .font(.caption).foregroundStyle(.secondary)
    }
}

/// A Claude API key, checked with Anthropic before it is saved (slides from audio).
struct ClaudeKeyCard: View {
    var onConnected: () -> Void = {}
    @State private var key = ""
    @State private var checking = false
    @State private var result: (ok: Bool, message: String)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Get a key at console.anthropic.com: add credit under Billing, then create a key under API keys.")
                .font(Signal.bodySm).foregroundStyle(Signal.inkMuted).fixedSize(horizontal: false, vertical: true)
            SecureField("sk-ant-...", text: $key)
                .textFieldStyle(.plain).font(Signal.mono(12))
                .padding(.horizontal, 10).frame(height: Signal.controlMD)
                .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(Signal.surfaceRaised))
                .overlay(RoundedRectangle(cornerRadius: Signal.rSM).stroke(Signal.lineStrong))
                .onSubmit { save() }
            HStack(spacing: 10) {
                // Reads the clipboard itself, so pasting works from a remote desktop too.
                PrimaryButton(title: "Paste key and connect", height: Signal.controlSM) {
                    let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    guard !clip.isEmpty else { result = (false, "The clipboard is empty. Copy the key first."); return }
                    key = clip
                    save()
                }
                .disabled(checking)
                PillButton(title: "Connect", height: Signal.controlSM) { save() }.disabled(checking || key.isEmpty)
                if checking { ProgressView().controlSize(.small) }
                Link("Get a key", destination: URL(string: "https://console.anthropic.com/settings/keys")!).font(Signal.bodySm)
            }
            if let r = result, !r.ok {
                Text(r.message).font(Signal.bodySm).foregroundStyle(Signal.warning).fixedSize(horizontal: false, vertical: true)
            }
            Text("Kept in this Mac's keychain, never in your library or show files.").font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Signal.surface))
        .overlay(RoundedRectangle(cornerRadius: Signal.rMD).stroke(Signal.line))
    }

    private func save() {
        guard !key.isEmpty else { return }
        checking = true
        Task {
            result = await Connector.saveClaudeKey(key)
            checking = false
            if result?.ok == true { key = ""; onConnected() }
        }
    }
}
/// saved, with a Paste key button that reads the clipboard directly.
struct OpenAIKeyCard: View {
    @State private var connected = Keychain.get(Keychain.openAI) != nil
    @State private var key = ""
    @State private var checking = false
    @State private var result: (ok: Bool, message: String)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if connected {
                HStack(spacing: 10) {
                    Badge(text: "Connected", tone: .success, dot: true)
                    Spacer()
                    Button("Remove key") { Keychain.set(Keychain.openAI, ""); connected = false; result = nil }
                }
                ImageModelPicker()
            } else {
                Text("Claude builds the service; OpenAI draws the pictures (title art, backgrounds, announcement graphics). Get a key at platform.openai.com: add credit under Billing, then create a key under API keys. It's OpenAI's developer account, separate from ChatGPT.")
                    .font(Signal.bodySm).foregroundStyle(Signal.inkMuted).fixedSize(horizontal: false, vertical: true)
                SecureField("sk-...", text: $key)
                    .textFieldStyle(.plain).font(Signal.mono(12))
                    .padding(.horizontal, 10).frame(height: Signal.controlMD)
                    .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(Signal.surfaceRaised))
                    .overlay(RoundedRectangle(cornerRadius: Signal.rSM).stroke(Signal.lineStrong))
                    .onSubmit { save() }
                HStack(spacing: 10) {
                    PrimaryButton(title: "Paste key and connect", height: Signal.controlSM) {
                        let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        guard !clip.isEmpty else { result = (false, "The clipboard is empty. Copy the key first."); return }
                        key = clip
                        save()
                    }
                    .disabled(checking)
                    PillButton(title: "Connect", height: Signal.controlSM) { save() }.disabled(checking || key.isEmpty)
                    if checking { ProgressView().controlSize(.small) }
                    Link("Get a key", destination: URL(string: "https://platform.openai.com/api-keys")!).font(Signal.bodySm)
                }
            }
            if let r = result, !r.ok {
                Text(r.message).font(Signal.bodySm).foregroundStyle(Signal.warning).fixedSize(horizontal: false, vertical: true)
            }
            Text("Kept in this Mac's keychain, never in your library or show files.").font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Signal.surface))
        .overlay(RoundedRectangle(cornerRadius: Signal.rMD).stroke(Signal.line))
    }

    private func save() {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return }
        guard k.hasPrefix("sk-") else { result = (false, "That doesn't look like an OpenAI API key. They start with sk-."); return }
        checking = true
        Task {
            // The models list is free to ask for and proves the key works.
            var req = URLRequest(url: URL(string: "https://api.openai.com/v1/models")!)
            req.setValue("Bearer \(k)", forHTTPHeaderField: "Authorization")
            let status = (try? await URLSession.shared.data(for: req)).flatMap { ($0.1 as? HTTPURLResponse)?.statusCode } ?? 0
            checking = false
            switch status {
            case 200:
                Keychain.set(Keychain.openAI, k)
                key = ""; connected = true; result = (true, "")
            case 401: result = (false, "OpenAI didn't accept that key. Check it at platform.openai.com, API keys.")
            case 403: result = (false, "That key isn't allowed here. Check its project's permissions at platform.openai.com.")
            case 0: result = (false, "Couldn't reach OpenAI. Check the internet connection.")
            default: result = (false, "OpenAI answered \(status). Try again in a moment.")
            }
        }
    }
}


/// Which OpenAI image model draws the graphics, picked from the models this key can use (asked of
/// OpenAI when the page opens), so a new or renamed model shows up without an app update.
struct ImageModelPicker: View {
    @State private var models: [String] = []
    @State private var choice = AssistantPrefs.imageModel
    @State private var loading = false
    @State private var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Picker("Image model", selection: $choice) {
                    ForEach(options, id: \.self) { Text(Self.describe($0)).tag($0) }
                }
                .onChange(of: choice) { _, v in AssistantPrefs.imageModel = v }
                if loading { ProgressView().controlSize(.small) }
                Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).help("Ask OpenAI again which image models this key can use")
            }
            Text(note ?? "Each image is billed to this OpenAI account. Sunburst is OpenAI's higher quality model, Flare its faster one.")
                .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
        }
        .task { await load() }
    }

    /// The models found, with the one in use kept even if OpenAI didn't list it.
    private var options: [String] { models.contains(choice) ? models : [choice] + models }

    static func describe(_ id: String) -> String {
        if id.hasSuffix("-sunburst") { return id + "  (higher quality)" }
        if id.hasSuffix("-flare") { return id + "  (faster)" }
        return id
    }

    private func load() async {
        guard let key = Keychain.get(Keychain.openAI) else { return }
        loading = true
        defer { loading = false }
        var req = URLRequest(url: URL(string: "https://api.openai.com/v1/models")!)
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = o["data"] as? [[String: Any]] else {
            note = "Couldn't ask OpenAI for its image models just now. The one shown is what Churchfront Screens uses."
            return
        }
        let ids = list.compactMap { $0["id"] as? String }.filter { $0.hasPrefix("gpt-image") || $0.hasPrefix("dall-e") }
        models = ids.sorted { $0.localizedStandardCompare($1) == .orderedDescending }
        note = models.isEmpty ? "This key doesn't list any image models. Check the project's model access at platform.openai.com." : nil
    }
}
