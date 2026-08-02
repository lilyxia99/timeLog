import Foundation

/// Where the widgets' ✎ button should go.
///
/// A widget cannot present a text field itself — iOS gives widgets no keyboard.
/// The closest thing to "prompt me for a note without leaving the Home Screen"
/// is running a Shortcut: a shortcut whose first action is *Ask for Input*
/// shows its prompt as an overlay and hands the text to this app's
/// `UpdateCurrentNoteIntent`, never fully opening the app.
///
/// Falls back to deep-linking into the app when no shortcut name is configured.
enum NoteShortcut {
    static let nameKey = "noteShortcutName"

    static func configuredName(defaults: UserDefaults? = nil) -> String {
        let store = defaults ?? UserDefaults(suiteName: AppGroup.id) ?? .standard
        return (store.string(forKey: nameKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func setName(_ name: String, defaults: UserDefaults? = nil) {
        let store = defaults ?? UserDefaults(suiteName: AppGroup.id) ?? .standard
        store.set(name.trimmingCharacters(in: .whitespacesAndNewlines), forKey: nameKey)
    }

    /// `shortcuts://run-shortcut?name=…` for a configured shortcut, otherwise
    /// the in-app note deep link.
    static func url(shortcutName: String) -> URL {
        let trimmed = shortcutName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              // Shortcut names are frequently Chinese and often contain spaces,
              // so they must be percent-encoded into the query.
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed),
              let url = URL(string: "shortcuts://run-shortcut?name=\(encoded)")
        else {
            return URL(string: "timelog://note")!
        }
        return url
    }

    static func url(defaults: UserDefaults? = nil) -> URL {
        url(shortcutName: configuredName(defaults: defaults))
    }
}

extension CharacterSet {
    /// `urlQueryAllowed` still permits `&`, `=` and `+`, which would corrupt a
    /// name carrying them.
    static let urlQueryValueAllowed: CharacterSet = {
        var set = CharacterSet.urlQueryAllowed
        set.remove(charactersIn: "&=+?#")
        return set
    }()
}
