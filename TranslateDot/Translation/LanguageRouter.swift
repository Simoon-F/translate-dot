import Foundation
import NaturalLanguage

enum QuickTranslationDirection: CaseIterable, Hashable, Sendable {
    case englishToChinese
    case chineseToEnglish

    var sourceIdentifier: String { self == .englishToChinese ? "en" : "zh-Hans" }
    var targetIdentifier: String { self == .englishToChinese ? "zh-Hans" : "en" }
    var shortcut: Character { self == .englishToChinese ? "1" : "2" }

    var title: String {
        switch self {
        case .englishToChinese:
            L10n.string("panel.english_to_chinese", defaultValue: "EN → ZH")
        case .chineseToEnglish:
            L10n.string("panel.chinese_to_english", defaultValue: "ZH → EN")
        }
    }

    var preferences: LanguageRoutingPreferences {
        LanguageRoutingPreferences(
            sourceLanguageIdentifier: sourceIdentifier,
            targetLanguageIdentifier: targetIdentifier,
            automaticallyReverseLanguages: false,
            reverseTargetLanguageIdentifier: sourceIdentifier
        )
    }
}

struct LanguageRoute: Sendable, Equatable {
    let source: Locale.Language?
    let target: Locale.Language
    let sourceWasRecognized: Bool
}

struct LanguageRoutingPreferences: Sendable, Equatable {
    var sourceLanguageIdentifier: String?
    var targetLanguageIdentifier: String
    var automaticallyReverseLanguages: Bool
    var reverseTargetLanguageIdentifier: String

    static let `default` = LanguageRoutingPreferences(
        sourceLanguageIdentifier: nil,
        targetLanguageIdentifier: "zh-Hans",
        automaticallyReverseLanguages: true,
        reverseTargetLanguageIdentifier: "en"
    )
}

struct LanguageRouter: Sendable {
    private static let chineseLanguageCodes: Set<String> = ["zh", "yue", "cmn", "wuu", "hak", "nan"]
    private static let lowConfidenceThreshold = 0.60

    func route(
        text: String,
        preferences: LanguageRoutingPreferences = .default
    ) -> LanguageRoute {
        routes(text: text, preferences: preferences)[0]
    }

    func routes(
        text: String,
        preferences: LanguageRoutingPreferences = .default
    ) -> [LanguageRoute] {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let hypotheses = Dictionary(uniqueKeysWithValues: recognizer.languageHypotheses(withMaximum: 3).map {
            ($0.key.rawValue, $0.value)
        })
        return routes(text: text, hypotheses: hypotheses, preferences: preferences)
    }

    /// Ordered recovery candidates. Only move past the first route if the
    /// framework cannot support or identify it; never override a fixed source.
    func routes(
        text: String,
        hypotheses: [String: Double],
        preferences: LanguageRoutingPreferences = .default
    ) -> [LanguageRoute] {
        if let identifier = preferences.sourceLanguageIdentifier {
            return [route(detectedLanguage: Locale.Language(identifier: identifier), preferences: preferences)]
        }

        let ranked = hypotheses.sorted {
            $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value
        }
        let confidence = ranked.first?.value ?? 0
        var identifiers = ranked.prefix(3).filter {
            $0.value >= max(0.10, confidence * 0.25)
        }.map(\.key)
        if Self.isASCIILatinText(text),
           confidence < Self.lowConfidenceThreshold {
            identifiers.insert("en", at: 0)
        } else if Self.isASCIILatinText(text), text.count <= 80,
                  text.split(whereSeparator: \.isWhitespace).count <= 8 {
            // A short product name can be confidently misclassified. English is
            // a final fallback only after the detected candidates are rejected.
            identifiers.append("en")
        }

        let target = Locale.Language(identifier: preferences.targetLanguageIdentifier)
        var routes: [LanguageRoute] = []
        for identifier in identifiers {
            let language = Self.normalizedAutoDetectedLanguage(
                Locale.Language(identifier: identifier), preferredTarget: target
            )
            let candidate = route(detectedLanguage: language, preferences: preferences)
            if !routes.contains(candidate) { routes.append(candidate) }
        }
        return routes.isEmpty ? [route(detectedLanguage: nil, preferences: preferences)] : routes
    }

    func route(
        detectedLanguage: Locale.Language?,
        preferences: LanguageRoutingPreferences = .default
    ) -> LanguageRoute {
        let defaultTarget = Locale.Language(identifier: preferences.targetLanguageIdentifier)
        let shouldReverse = preferences.automaticallyReverseLanguages
            && detectedLanguage.map { Self.sameLanguageFamily($0, defaultTarget) } == true
        let target = shouldReverse
            ? Locale.Language(identifier: preferences.reverseTargetLanguageIdentifier)
            : defaultTarget
        return LanguageRoute(
            source: detectedLanguage,
            target: target,
            sourceWasRecognized: detectedLanguage != nil
        )
    }

    static func isChinese(_ language: Locale.Language) -> Bool {
        let identifier = language.minimalIdentifier.lowercased()
        let primaryCode = identifier.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? identifier
        return chineseLanguageCodes.contains(primaryCode)
    }

    static func sameLanguageFamily(_ lhs: Locale.Language, _ rhs: Locale.Language) -> Bool {
        if isChinese(lhs) && isChinese(rhs) { return true }
        return lhs.languageCode?.identifier == rhs.languageCode?.identifier
    }

    static func normalizedAutoDetectedLanguage(
        _ detectedLanguage: Locale.Language?,
        preferredTarget: Locale.Language
    ) -> Locale.Language? {
        guard let detectedLanguage, isChinese(detectedLanguage) else {
            return detectedLanguage
        }

        // Very short Chinese text is frequently classified as Traditional Chinese or Cantonese
        // even when its characters are shared with Simplified Chinese. Reuse the user's chosen
        // Chinese variant so the same installed model works consistently in both directions.
        if isChinese(preferredTarget) {
            return Locale.Language(identifier: canonicalTranslationIdentifier(for: preferredTarget))
        }
        // NaturalLanguage recognizes Chinese dialects that Translation does not
        // expose as model identifiers, including when the target is not Chinese.
        return Locale.Language(identifier: detectedLanguage.script?.identifier == "Hant" ? "zh-Hant" : "zh-Hans")
    }

    static func canonicalTranslationIdentifier(for language: Locale.Language) -> String {
        guard language.languageCode?.identifier == "zh" else {
            return language.minimalIdentifier
        }
        return language.script?.identifier == "Hant" ? "zh-Hant" : "zh-Hans"
    }

    private static func isASCIILatinText(_ text: String) -> Bool {
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        guard !letters.isEmpty else { return false }
        return letters.allSatisfy { scalar in
            (65...90).contains(scalar.value) || (97...122).contains(scalar.value)
        }
    }
}
