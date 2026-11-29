import Foundation
import XCTest
@testable import TranslateDot

final class LanguageRouterTests: XCTestCase {
    private let router = LanguageRouter()

    func testChineseRoutesToEnglish() {
        assertRoute("zh", target: "en")
    }

    func testSimplifiedChineseRoutesToEnglish() {
        assertRoute("zh-Hans", target: "en")
    }

    func testTraditionalChineseRoutesToEnglish() {
        assertRoute("zh-Hant", target: "en")
    }

    func testCantoneseRoutesToEnglish() {
        assertRoute("yue", target: "en")
    }

    func testEnglishRoutesToSimplifiedChinese() {
        assertRoute("en", target: "zh-Hans")
    }

    func testJapaneseRoutesToSimplifiedChinese() {
        assertRoute("ja", target: "zh-Hans")
    }

    func testUnknownRoutesToSimplifiedChinese() {
        let route = router.route(detectedLanguage: nil)
        assertSimplifiedChinese(route.target)
        XCTAssertNil(route.source)
    }

    func testLowConfidenceCommandLineTextFallsBackToEnglish() {
        assertEnglishTechnicalText("npx changelogithub")
        assertEnglishTechnicalText("npm install")
    }

    func testLowConfidenceProductPhraseFallsBackToEnglish() {
        assertEnglishTechnicalText("Developer Program")
    }

    func testAmbiguousShortChineseTextUsesPreferredSimplifiedModel() {
        let route = router.route(text: "原因")
        XCTAssertEqual(route.source?.languageCode?.identifier, "zh")
        XCTAssertEqual(route.source?.script?.identifier, "Hans")
        XCTAssertEqual(route.target.languageCode?.identifier, "en")
    }

    func testConfidentShortLatinLanguageIsPreserved() {
        let route = router.route(text: "bonjour")
        XCTAssertEqual(route.source?.languageCode?.identifier, "fr")
        assertSimplifiedChinese(route.target)
    }

    func testFixedSourceLanguageOverridesTechnicalTextFallback() {
        let preferences = LanguageRoutingPreferences(
            sourceLanguageIdentifier: "de",
            targetLanguageIdentifier: "zh-Hans",
            automaticallyReverseLanguages: true,
            reverseTargetLanguageIdentifier: "en"
        )
        let route = router.route(text: "Developer Program", preferences: preferences)
        XCTAssertEqual(route.source?.languageCode?.identifier, "de")
    }

    func testCustomFixedTargetLanguage() {
        let preferences = LanguageRoutingPreferences(
            sourceLanguageIdentifier: nil,
            targetLanguageIdentifier: "ja",
            automaticallyReverseLanguages: false,
            reverseTargetLanguageIdentifier: "en"
        )
        let route = router.route(
            detectedLanguage: Locale.Language(identifier: "en"),
            preferences: preferences
        )
        XCTAssertEqual(route.target.languageCode?.identifier, "ja")
    }

    func testCustomReverseLanguage() {
        let preferences = LanguageRoutingPreferences(
            sourceLanguageIdentifier: nil,
            targetLanguageIdentifier: "ja",
            automaticallyReverseLanguages: true,
            reverseTargetLanguageIdentifier: "fr"
        )
        let route = router.route(
            detectedLanguage: Locale.Language(identifier: "ja"),
            preferences: preferences
        )
        XCTAssertEqual(route.target.languageCode?.identifier, "fr")
    }

    func testChineseVariantsBelongToSameLanguageFamily() {
        XCTAssertTrue(LanguageRouter.sameLanguageFamily(
            Locale.Language(identifier: "zh-Hant"),
            Locale.Language(identifier: "zh-Hans")
        ))
    }

    func testAutoDetectedChineseUsesPreferredSimplifiedVariant() {
        let normalized = LanguageRouter.normalizedAutoDetectedLanguage(
            Locale.Language(identifier: "yue"),
            preferredTarget: Locale.Language(identifier: "zh-Hans")
        )
        XCTAssertEqual(normalized?.languageCode?.identifier, "zh")
        XCTAssertEqual(normalized?.script?.identifier, "Hans")
    }

    func testAutoDetectedChineseUsesPreferredTraditionalVariant() {
        let normalized = LanguageRouter.normalizedAutoDetectedLanguage(
            Locale.Language(identifier: "zh-Hans"),
            preferredTarget: Locale.Language(identifier: "zh-Hant")
        )
        XCTAssertEqual(normalized?.languageCode?.identifier, "zh")
        XCTAssertEqual(normalized?.script?.identifier, "Hant")
    }

    func testSupportedChineseIdentifiersRemainVisibleAsSimplifiedAndTraditional() {
        XCTAssertEqual(
            LanguageRouter.canonicalTranslationIdentifier(for: Locale.Language(identifier: "zh")),
            "zh-Hans"
        )
        XCTAssertEqual(
            LanguageRouter.canonicalTranslationIdentifier(for: Locale.Language(identifier: "zh-TW")),
            "zh-Hant"
        )
    }

    func testUnsupportedShortLatinDetectionHasEnglishRecoveryCandidate() {
        let routes = router.routes(text: "TranslateDot", hypotheses: ["cy": 0.95, "en": 0.05])
        XCTAssertEqual(routes.map { $0.source?.languageCode?.identifier }, ["cy", "en"])
    }

    func testConfidentFrenchRemainsFirstCandidate() {
        let routes = router.routes(text: "bonjour", hypotheses: ["fr": 0.98, "de": 0.02])
        XCTAssertEqual(routes.map { $0.source?.languageCode?.identifier }, ["fr", "en"])
    }

    func testUnrelatedLowConfidenceCandidatesAreExcluded() {
        let routes = router.routes(text: "Привет", hypotheses: ["ru": 0.8, "uk": 0.18, "bg": 0.02])
        XCTAssertEqual(routes.map { $0.source?.languageCode?.identifier }, ["ru"])
    }

    func testLongUnsupportedPassageDoesNotDefaultToEnglish() {
        let routes = router.routes(
            text: String(repeating: "unsupported passage ", count: 10), hypotheses: ["cy": 0.99]
        )
        XCTAssertEqual(routes.map { $0.source?.languageCode?.identifier }, ["cy"])
    }

    func testFixedSourceHasNoRecoveryCandidates() {
        var preferences = LanguageRoutingPreferences.default
        preferences.sourceLanguageIdentifier = "cy"
        let routes = router.routes(text: "TranslateDot", hypotheses: ["en": 0.9], preferences: preferences)
        XCTAssertEqual(routes.map { $0.source?.languageCode?.identifier }, ["cy"])
    }

    func testChineseDialectIsNormalizedForNonChineseTargetAndDeduplicated() {
        var preferences = LanguageRoutingPreferences.default
        preferences.targetLanguageIdentifier = "ja"
        let routes = router.routes(text: "原因", hypotheses: ["yue": 0.6, "zh-Hant": 0.4], preferences: preferences)
        XCTAssertEqual(routes.count, 1)
        XCTAssertEqual(routes.first?.source?.languageCode?.identifier, "zh")
        XCTAssertEqual(routes.first?.source?.script?.identifier, "Hant")
        XCTAssertEqual(routes.first?.target.languageCode?.identifier, "ja")
    }

    private func assertRoute(_ source: String, target: String) {
        let language = Locale.Language(identifier: source)
        let route = router.route(detectedLanguage: language)
        if target == "zh-Hans" {
            assertSimplifiedChinese(route.target)
        } else {
            XCTAssertEqual(route.target.languageCode?.identifier, target)
        }
        XCTAssertEqual(route.source, language)
    }

    private func assertEnglishTechnicalText(_ text: String) {
        let route = router.route(text: text)
        XCTAssertEqual(route.source?.languageCode?.identifier, "en")
        assertSimplifiedChinese(route.target)
    }

    private func assertSimplifiedChinese(_ language: Locale.Language) {
        XCTAssertEqual(language.languageCode?.identifier, "zh")
        XCTAssertEqual(language.script?.identifier, "Hans")
    }
}
