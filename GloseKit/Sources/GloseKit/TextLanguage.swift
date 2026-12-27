import Foundation
import NaturalLanguage

public enum TextLanguage: String, Sendable, CaseIterable {
    case french = "fr", english = "en"

    public var other: TextLanguage { self == .french ? .english : .french }
    public var locale: Locale.Language { Locale.Language(identifier: rawValue) }

    /// Returns nil if the text is too short or too ambiguous to decide.
    public static func detect(_ text: String) -> TextLanguage? {
        let r = NLLanguageRecognizer()
        r.languageConstraints = [.french, .english]
        r.processString(text)
        guard let (best, confidence) = r.languageHypotheses(withMaximum: 1).first, confidence > 0.75 else { return nil }
        return TextLanguage(rawValue: best.rawValue)
    }
}
