import XCTest
@testable import iqos_tool

/// A translated string with the wrong C format specifier is not a cosmetic problem:
/// `String(format:)` traps when the argument types do not match, which crashed the
/// statistics screen the moment it opened in Chinese. The catalog is checked here so
/// it cannot happen again.
final class LocalizationFormatTests: XCTestCase {
    private static let languages = ["en", "zh-Hans", "zh-Hant"]

    /// The catalogs are read from the source tree, next to this file.
    private func catalog(_ language: String) throws -> [String: String] {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("iqos_tool/\(language).lproj/Localizable.strings")
        let text = try String(contentsOf: root, encoding: .utf8)

        var entries: [String: String] = [:]
        for line in text.split(separator: "\n") where line.hasPrefix("\"") {
            guard let equals = line.range(of: "\" = \"") else { continue }
            let key = String(line[line.startIndex..<equals.lowerBound].dropFirst())
            let rest = line[equals.upperBound...]
            guard let closing = rest.range(of: "\";") else { continue }
            entries[key] = String(rest[rest.startIndex..<closing.lowerBound])
        }
        return entries
    }

    private func specifiers(_ value: String) -> [String] {
        let pattern = try! NSRegularExpression(pattern: "%(?:@|lld|ld|d|lf|f|\\.[0-9]+f|s)")
        let range = NSRange(value.startIndex..., in: value)
        return pattern.matches(in: value, range: range).compactMap {
            Range($0.range, in: value).map { String(value[$0]) }
        }
    }

    func testEveryTranslationKeepsTheFormatSpecifiersOfItsKey() throws {
        let english = try catalog("en")

        for language in Self.languages where language != "en" {
            let translated = try catalog(language)
            for (key, englishValue) in english {
                let expected = specifiers(englishValue)
                guard !expected.isEmpty else { continue }
                let actual = specifiers(translated[key] ?? "")
                XCTAssertEqual(
                    actual,
                    expected,
                    "\(language): \"\(key)\" would trap String(format:) — specifiers must match"
                )
            }
        }
    }

    func testEveryKeyIsPresentInEveryLanguage() throws {
        let english = Set(try catalog("en").keys)
        for language in Self.languages where language != "en" {
            let translated = Set(try catalog(language).keys)
            XCTAssertTrue(english.subtracting(translated).isEmpty, "\(language) is missing keys")
        }
    }
}
