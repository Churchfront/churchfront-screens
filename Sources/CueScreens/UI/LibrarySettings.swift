import SwiftUI
import AppKit

/// Settings, Library and Backups: where the library is, its automatic backups (slides and
/// settings only, never media), and media that's missing or kept somewhere temporary.
struct LibrarySettings: View {
    @State private var backups = Backups.shared
    @State private var restoring: Backups.Entry?
    @State private var missing: [MediaCheck.Item] = []
    @State private var temporary: [MediaCheck.Item] = []
    @State private var note: String?
    var store = Store.shared

    private static let when: DateFormatter = {
        let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short; f.doesRelativeDateFormatting = true; return f
    }()

    var body: some View {
        Form {
            Section("Library") {
                LabeledContent("Folder") {
                    Button(store.root.path) { NSWorkspace.shared.activateFileViewerSelecting([store.root]) }.buttonStyle(.link)
                }
                if Store.openedWithoutSaving {
                    Label(store.refusal.map { "Opened without saving. \($0.title). \($0.message)" }
                          ?? "Opened without saving: another Mac had this library open. Changes here aren't saved.", systemImage: "lock")
                        .foregroundStyle(Signal.warning)
                }
                ForEach(store.unreadNotes, id: \.self) { n in
                    Label(n, systemImage: "exclamationmark.triangle").foregroundStyle(Signal.warning)
                }
                HStack {
                    Button("Move Library…") { moveLibrary() }
                    Button("Open Another Library…") { openLibrary() }
                    if LibraryLocation.isCustom { Button("Use \(LibraryLocation.defaultName)") { switchTo(nil, why: tr("use the library in \(LibraryLocation.defaultName)")) } }
                }
                Text("Slides and settings live here. Pictures, videos and sounds stay where they are (your media folders) and are linked, so the library stays small. A library in a OneDrive or Dropbox folder is copied off this Mac too; open it on one Mac at a time (Churchfront Screens warns if another has it open).")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("Last backup") {
                    Text(backups.entries.first.map { Self.when.string(from: $0.date) } ?? tr("None yet"))
                }
                HStack {
                    Button("Back up now") { note = backups.backUp(note: "by hand") == nil ? tr("Not backed up.") : tr("Backed up.") }
                    Button("Show backups in Finder") {
                        try? FileManager.default.createDirectory(at: backups.folder, withIntermediateDirectories: true)
                        NSWorkspace.shared.activateFileViewerSelecting([backups.folder])
                    }.buttonStyle(.link)
                }
                if let e = backups.lastError { Text(e).font(.caption).foregroundStyle(Signal.warning) }
                ForEach(backups.entries.prefix(10)) { e in
                    HStack {
                        Text(Self.when.string(from: e.date))
                        Text(tr("\(e.presentations) presentations") + (e.note.isEmpty || e.note == "daily" ? "" : ", \(e.note)"))
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Restore…") { restoring = e }
                    }
                }
                if backups.entries.count > 10 { Text("\(backups.entries.count - 10) older in Finder.").font(.caption).foregroundStyle(.secondary) }
                Text("Every day Churchfront Screens saves a copy of your slides and settings (not media), keeping the last \(Backups.keep). The files as they were before an upgrade are kept as well, the last \(Backups.keepOriginals). Restoring makes a backup of now first, and Edit > Undo takes it back. Screens keep their outputs.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("Backups") }

            Section {
                if missing.isEmpty {
                    Label("Every media file is where the library expects it.", systemImage: "checkmark.circle").foregroundStyle(Signal.success)
                } else {
                    ForEach(missing) { m in row(m, missing: true) }
                }
                if !temporary.isEmpty {
                    Text("In Downloads or on the Desktop, where they're easy to clean up by mistake:").font(.caption).foregroundStyle(.secondary)
                    ForEach(temporary) { m in row(m, missing: false) }
                }
                HStack {
                    Button("Check again") { check() }
                    if let n = note { Text(n).font(.caption).foregroundStyle(.secondary) }
                }
            } header: { Text(tr("Media") + (missing.isEmpty ? "" : ": \(missing.count) missing")) }
        }
        .formStyle(.grouped)
        .onAppear { backups.refresh(); check() }
        .confirmationDialog("Restore the backup from \(restoring.map { Self.when.string(from: $0.date) } ?? "")?",
                            isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } }), presenting: restoring) { e in
            Button("Restore") {
                do {
                    let unread = try backups.restore(e)
                    note = tr("Restored. Edit > Undo takes it back.") + (unread.isEmpty ? "" : tr(" Not in it: ") + unread.joined(separator: "; "))
                } catch { note = tr("Couldn't restore that backup: \(error.localizedDescription)") }
                check()
            }
        } message: { e in
            Text("Your slides, playlists and settings go back to how they were then (\(e.presentations) presentations). A backup of now is made first. Media files aren't touched.")
        }
    }

    private func row(_ m: MediaCheck.Item, missing: Bool) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: missing ? "exclamationmark.triangle.fill" : "tray.and.arrow.down")
                .foregroundStyle(missing ? Signal.warning : Signal.inkMuted)
            VStack(alignment: .leading, spacing: 2) {
                Text((m.path as NSString).lastPathComponent).lineLimit(1)
                Text(tr("Used by ") + m.usedBy.prefix(3).joined(separator: ", ") + (m.usedBy.count > 3 ? tr(" and \(m.usedBy.count - 3) more") : "")
                     + " · " + (m.path as NSString).deletingLastPathComponent)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if missing {
                Button("Locate…") { locate(m) }
            } else {
                // Not without saving: the file would move and the library would still point at the old place.
                Button("Move to media folder…") { moveIn(m) }.disabled(Store.openedWithoutSaving)
            }
        }
    }

    // MARK: Library location

    private func pickFolder(_ message: String) -> URL? {
        let panel = NSOpenPanel()
        panel.message = message
        panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func moveLibrary() {
        guard let folder = pickFolder(tr("Choose where to keep your Churchfront Screens library")) else { return }
        if LibraryLocation.isLibrary(folder) {
            return switchTo(folder, why: tr("open the library already in \(folder.lastPathComponent) (yours here isn't copied)"))
        }
        let dest = LibraryLocation.moveTarget(in: folder)
        if dest.standardizedFileURL.path == store.root.standardizedFileURL.path { note = tr("That's where the library already is."); return }
        if LibraryLocation.isLibrary(dest) {
            return switchTo(dest, why: tr("open the library already in \(dest.path) (yours here isn't copied)"))
        }
        store.saveNow()
        do {
            try LibraryLocation.copyLibrary(from: store.root, to: dest)
        } catch {
            note = tr("Couldn't copy the library: \(error.localizedDescription)")
            return
        }
        switchTo(dest, why: tr("use the copy in \(dest.path). The library in \(store.root.path) stays as it is, as a spare"))
    }

    private func openLibrary() {
        guard let folder = pickFolder(tr("Choose a folder with a Churchfront Screens library in it (or an empty folder for a new library)")) else { return }
        // A library may be the folder itself or one inside it, under either name.
        let inside = [LibraryLocation.folderName, LibraryLocation.earlierFolderName].map { folder.appendingPathComponent($0) }
        let target = LibraryLocation.isLibrary(folder) ? folder : (inside.first(where: LibraryLocation.isLibrary) ?? folder)
        switchTo(target, why: LibraryLocation.isLibrary(target) ? tr("open the library in \(target.path)") : tr("start a new library in \(target.path)"))
    }

    /// Saves the choice and relaunches; the screens engine is replaced when it has the old library.
    private func switchTo(_ url: URL?, why: String) {
        let a = NSAlert()
        a.messageText = tr("Relaunch Churchfront Screens?")
        a.informativeText = tr("Churchfront Screens will relaunch to \(why). The screens go dark for a moment.")
        a.addButton(withTitle: tr("Relaunch"))
        a.addButton(withTitle: tr("Cancel"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        store.saveNow()
        LibraryLocation.set(url)
        LibraryLock.release()
        ScreensEngineLink.relaunch()
    }

    private func check() {
        missing = MediaCheck.missing()
        temporary = MediaCheck.temporary()
    }

    private func locate(_ m: MediaCheck.Item) {
        let panel = NSOpenPanel()
        panel.message = tr("Find \((m.path as NSString).lastPathComponent)")
        panel.canChooseDirectories = false
        if let f = MediaCheck.mainFolder { panel.directoryURL = f }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        MediaCheck.relink(m.path, to: url.path)
        note = tr("Linked \(url.lastPathComponent).")
        check()
    }

    private func moveIn(_ m: MediaCheck.Item) {
        let panel = NSOpenPanel()
        panel.message = tr("Choose the folder to move \((m.path as NSString).lastPathComponent) into")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        if let f = MediaCheck.mainFolder { panel.directoryURL = f }
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        do {
            let new = try MediaCheck.move(m.path, into: folder)
            note = tr("Moved to \((new as NSString).deletingLastPathComponent).")
        } catch {
            note = tr("Couldn't move it: \(error.localizedDescription)")
        }
        check()
    }
}
