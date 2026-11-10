import Foundation

/// Live Activities receive only the interface language, never account data.
enum ListeningCopy {
    static func text(_ key: String, language: String? = nil) -> String {
        let selection = language ?? UserDefaults.standard.string(forKey: "leafhour.interface-language.v1")
        if let selection, ["zh-Hans", "en", "ja"].contains(selection),
           let path = Bundle.main.path(forResource: selection, ofType: "lproj"), let bundle = Bundle(path: path) {
            return bundle.localizedString(forKey: key, value: key, table: "Localizable")
        }
        return Bundle.main.localizedString(forKey: key, value: key, table: "Localizable")
    }
}
