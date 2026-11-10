import Foundation

/// Interface language is independent of a book's text, translations and voices.
public enum InterfaceLanguage: String, CaseIterable, Sendable {
    case chinese = "zh-Hans", japanese = "ja", english = "en"
    public static let preferenceKey = "leafhour.interface-language.v1"
    public var locale: Locale { Locale(identifier: rawValue) }
    public var nativeName: String { switch self { case .chinese: "简体中文"; case .japanese: "日本語"; case .english: "English" } }
    public var webPath: String { self == .chinese ? "zh-hans" : rawValue }
    public static func resolve(selection: String, preferred: [String]) -> Self {
        if let selected = Self(rawValue: selection) { return selected }
        for code in preferred {
            switch code.lowercased().split(separator: "-").first {
            case "zh": return .chinese
            case "ja": return .japanese
            case "en": return .english
            default: continue
            }
        }
        return .english
    }
    public static func current(defaults: UserDefaults = .standard, preferred: [String] = Locale.preferredLanguages) -> Self {
        resolve(selection: defaults.string(forKey: preferenceKey) ?? "system", preferred: preferred)
    }
    public static func saveSelection(_ value: String, defaults: UserDefaults = .standard) {
        defaults.set(Self(rawValue: value)?.rawValue ?? "system", forKey: preferenceKey)
    }
}

/// A product-owned literal, with interpolated data kept separate from its key.
/// Do not construct this from book text, user writing or model responses.
public struct InterfaceText: ExpressibleByStringLiteral, ExpressibleByStringInterpolation, Sendable {
    public let key: String
    public let arguments: [String]
    public init(stringLiteral value: String) { key = value; arguments = [] }
    public init(stringInterpolation: StringInterpolation) { key = stringInterpolation.key; arguments = stringInterpolation.arguments }
    public struct StringInterpolation: StringInterpolationProtocol {
        var key = ""
        var arguments: [String] = []
        public init(literalCapacity: Int, interpolationCount: Int) { key.reserveCapacity(literalCapacity); arguments.reserveCapacity(interpolationCount) }
        public mutating func appendLiteral(_ literal: String) { key += literal }
        public mutating func appendInterpolation<T>(_ value: T) { key += "{\(arguments.count)}"; arguments.append(String(describing: value)) }
    }
    public func render(template: String) -> String {
        // One pass: a title containing "{1}" cannot expand another argument.
        var result = "", index = template.startIndex
        while index < template.endIndex {
            if template[index] == "{", let end = template[index...].firstIndex(of: "}"),
               let number = Int(template[template.index(after: index)..<end]), arguments.indices.contains(number) {
                result += arguments[number]; index = template.index(after: end)
            } else { result.append(template[index]); index = template.index(after: index) }
        }
        return result
    }
}

public enum InterfaceCopy {
    public static func text(_ value: InterfaceText, language: InterfaceLanguage = .current(), bundle: Bundle = .main) -> String {
        let localized = bundle.path(forResource: language.rawValue, ofType: "lproj").flatMap(Bundle.init(path:))
        let template = localized?.localizedString(forKey: value.key, value: value.key, table: "Localizable") ?? value.key
        return value.render(template: template)
    }
}
