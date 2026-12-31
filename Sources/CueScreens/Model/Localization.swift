import Foundation

// The interface in more than one language. English is written in the code and is the key; the other languages are in
// Resources/<language>.lproj/Localizable.strings, which make_app.sh copies into the app. SwiftUI looks up literal
// text on its own (Text("Next")). Text that passes through a String (a title handed to one of our own controls, an
// alert, a status line) is looked up with tr("...").
//
// What people make or what is stored stays as it is: names of songs, looks and macros, section names (Verse, Chorus),
// command words, the activity log, and what the Claude tools read and answer.

/// Text for tr(): a literal whose \( ) parts become %@ in the key. Unlike String(localized:), numbers go in exactly
/// as Swift prints them (port 8080, not 8,080), and other % signs mean nothing.
struct TranslatedText: ExpressibleByStringInterpolation {
    struct StringInterpolation: StringInterpolationProtocol {
        var key = "", values: [String] = []
        init(literalCapacity: Int, interpolationCount: Int) {}
        mutating func appendLiteral(_ s: String) { key += s }
        mutating func appendInterpolation<T>(_ v: T) { key += "%@"; values.append(String(describing: v)) }
    }
    let key: String, values: [String]
    init(stringLiteral s: String) { key = s; values = [] }
    init(stringInterpolation i: StringInterpolation) { key = i.key; values = i.values }

    /// The format with the values in it: %@ takes the next one, %2$@ the second. A translation may leave one out
    /// (Chinese has no plural "s").
    static func fill(_ format: String, _ values: [String]) -> String {
        guard !values.isEmpty else { return format }
        var out = "", rest = Substring(format), next = 0
        while let at = rest.firstIndex(of: "%") {
            out += rest[..<at]
            let after = rest[rest.index(after: at)...]
            let digits = after.prefix { $0.isASCII && $0.isNumber }
            let tail = after.dropFirst(digits.count)
            if after.hasPrefix("@") {
                out += next < values.count ? values[next] : ""
                next += 1; rest = after.dropFirst()
            } else if let n = Int(digits), tail.hasPrefix("$@") {
                out += values.indices.contains(n - 1) ? values[n - 1] : ""
                rest = tail.dropFirst(2)
            } else {
                out += "%"; rest = after
            }
        }
        return out + rest
    }
}

/// A literal in the app's language.
func tr(_ t: TranslatedText) -> String {
    TranslatedText.fill(Bundle.main.localizedString(forKey: t.key, value: t.key, table: nil), t.values)
}

/// A word that means different things in different places ("Message" the layer, and "Message" the sermon) is looked up
/// as "Message {sermon}". English has the one word for both.
func tr(_ t: TranslatedText, meaning: String) -> String {
    TranslatedText.fill(Bundle.main.localizedString(forKey: "\(t.key) {\(meaning)}", value: t.key, table: nil), t.values)
}
func trKnown(_ s: String, meaning: String) -> String {
    Bundle.main.localizedString(forKey: "\(s) {\(meaning)}", value: trKnown(s), table: nil)
}

/// Text only known when the app runs, from a fixed set (an enum's raw value, "Off"). Text that isn't in the
/// language file comes back as it is.
func trKnown(_ s: String) -> String {
    s.isEmpty ? s : Bundle.main.localizedString(forKey: s, value: s, table: nil)
}

/// A control service's status. The services keep it in English, because the app checks how it starts.
func trStatus(_ s: String) -> String {
    for start in ["Listening on ", "Starting on ", "Waiting for the network: "] where s.hasPrefix(start) {
        return TranslatedText.fill(trKnown(start + "%@"), [String(s.dropFirst(start.count))])
    }
    return trKnown(s)
}

/// The app's language: English until Settings, General says otherwise: another language, or the same as the Mac. It is
/// kept with this Mac's preferences, not in the library, in the same place System Settings keeps an app's language, so
/// the two always agree. macOS reads it when an app opens, so a change shows the next time.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system = "", english = "en", traditionalChinese = "zh-Hant"
    var id: String { rawValue }

    private static let key = "AppleLanguages"
    /// Set when "Same as this Mac" is picked, which otherwise looks the same as nothing picked.
    private static let followKey = "languageFollowsMac"

    /// What was picked when the app opened: what it is showing now.
    static let launched = chosen

    /// The language picked for this app only; the Mac's own list doesn't count.
    static var chosen: AppLanguage {
        get { stored.map(from) ?? (UserDefaults.standard.bool(forKey: followKey) ? .system : .english) }
        set {
            UserDefaults.standard.set(newValue == .system, forKey: followKey)
            if newValue == .system { UserDefaults.standard.removeObject(forKey: key) }
            else { UserDefaults.standard.set([newValue == .traditionalChinese ? "zh-Hant-TW" : newValue.rawValue], forKey: key) }
        }
    }

    private static var stored: String? {
        guard let domain = Bundle.main.bundleIdentifier else { return nil }
        return (UserDefaults.standard.persistentDomain(forName: domain)?[key] as? [String])?.first
    }

    /// With nothing picked macOS would use the Mac's language, so English is written down as the pick. Call before
    /// anything is shown: text already looked up keeps its language.
    static func startInEnglish() {
        if Bundle.main.bundleIdentifier != nil, stored == nil, chosen == .english { chosen = .english }
    }

    /// Any language the app doesn't have shows in English.
    static func from(_ code: String) -> AppLanguage {
        code.hasPrefix("zh-Hant") || code.hasPrefix("zh-TW") || code.hasPrefix("zh-HK") ? .traditionalChinese : .english
    }
}
