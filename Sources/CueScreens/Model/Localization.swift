import Foundation

/// The app's text in the language the user picked. The English text is the key: a string with no
/// entry in the language file shows in English, so a partly translated language still works.
///
/// Language files are `Resources/Locales/<code>.json`: a flat object of English text → translation.
/// `Tools/make_app.sh` copies them into the app. To add a language, add its file and a choice in
/// Settings, General. Strings with a count or a name in them stay in code for now: write them as
/// the English sentence and translate the whole sentence, not the pieces.
enum L10n {
    /// The UserDefaults key for the picked language: "system" (follow macOS), "en" or "de".
    static let preferenceKey = "appLanguage"

    /// The language in use right now.
    static var code: String {
        let picked = UserDefaults.standard.string(forKey: preferenceKey) ?? "system"
        if picked != "system" { return picked }
        let first = Locale.preferredLanguages.first ?? "en"
        return first.hasPrefix("de") ? "de" : "en"
    }

    /// The text for an English key in the language in use.
    /// Words that are never translated, whatever a language file says: the app's name and the wordmark
    /// that sits beside the logo. A translation for them is ignored.
    static let untranslated: Set<String> = [AppIdentity.name, "SCREENS"]

    static func t(_ key: String) -> String {
        if untranslated.contains(key) { return key }
        let c = code
        lock.lock(); defer { lock.unlock() }
        if loaded?.code != c { loaded = (c, table(for: c)) }
        return loaded?.table[key] ?? key
    }

    private static let lock = NSLock()
    private static var loaded: (code: String, table: [String: String])?

    private static func table(for code: String) -> [String: String] {
        guard code != "en" else { return [:] }
        var url = Bundle.main.url(forResource: code, withExtension: "json", subdirectory: "Locales")
        #if DEBUG
        if url == nil {
            // A development build runs from .build, next to the project's Resources. Debug only, as in Bible.swift.
            let here = URL(fileURLWithPath: #filePath)
            url = here.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("Resources/Locales/\(code).json")
        }
        #endif
        guard let url, let data = try? Data(contentsOf: url),
              let table = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return table
    }
}
