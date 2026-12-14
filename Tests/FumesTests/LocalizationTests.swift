import XCTest
import FumesCore
@testable import Fumes

final class LocalizationTests: XCTestCase {
    func testTranslationsCoverSourceAndMatchFormats() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var keys = Set<String>()
        for case let file as URL in files where file.pathExtension == "swift" {
            let code = try String(contentsOf: file, encoding: .utf8)
            for match in code.matches(of: #/\bL\("([^"]+)"/#) {
                keys.insert(String(match.1))
            }
            let literal = #/(?:\b(?:Text|Button|Toggle|Label|Link|help|accessibilityLabel|accessibilityHint|value)\(\s*(?:verbatim:\s*)?|(?:problem|message|title|body)\s*=\s*)"/#
            for match in code.matches(of: literal) {
                XCTFail("Texto sem tradução em \(file.lastPathComponent): \(match.0)")
            }
        }

        for language in ["en", "pt-BR"] {
            func table(_ ext: String) throws -> [String: Any] {
                let file = try XCTUnwrap(textBundle.url(forResource: "Localizable", withExtension: ext,
                                                        subdirectory: nil, localization: language))
                XCTAssertEqual(file.deletingLastPathComponent().lastPathComponent.lowercased(), language.lowercased() + ".lproj")
                return try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any])
            }
            let strings = try XCTUnwrap(table("strings") as? [String: String])
            let plurals = try table("stringsdict")
            XCTAssertEqual(keys, Set(strings.keys).union(plurals.keys), language)
            for (key, translation) in strings {
                XCTAssertFalse(translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, key)
                XCTAssertEqual(translation.filter { $0 == "%" }.count, key.filter { $0 == "%" }.count, key)
                XCTAssertEqual(translation.matches(of: #/%@/#).count, key.matches(of: #/%@/#).count, key)
            }
            let average = try XCTUnwrap(plurals["dailyAverage"] as? [String: Any])
            XCTAssertEqual(average["NSStringLocalizedFormatKey"] as? String, "%#@days@")
            let days = try XCTUnwrap(average["days"] as? [String: String])
            XCTAssertEqual(days["NSStringFormatSpecTypeKey"], "NSStringPluralRuleType")
            XCTAssertEqual(days["NSStringFormatValueTypeKey"], "ld")
            for form in ["one", "other"] {
                let phrase = try XCTUnwrap(days[form])
                XCTAssertEqual(phrase.matches(of: #/%ld/#).count, 1)
                XCTAssertEqual(phrase.filter { $0 == "%" }.count, 1)
            }
        }
    }

    func testLanguageSelection() {
        for (language, expected) in [("en", "en"), ("pt-BR", "pt-br"), ("pt-PT", "pt-br"), ("fr", "en")] {
            let selected = Bundle.preferredLocalizations(from: ["en", "pt-BR"], forPreferences: [language])
            XCTAssertEqual(selected.first?.lowercased(), expected)
        }
        XCTAssertTrue(["Daily average · 1 day", "Média diária · 1 dia"].contains(dailyAverage(1)))
        XCTAssertTrue(["Daily average · 7 days", "Média diária · 7 dias"].contains(dailyAverage(7)))
    }
}
