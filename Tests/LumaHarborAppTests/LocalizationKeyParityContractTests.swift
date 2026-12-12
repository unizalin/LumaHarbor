import Foundation
import XCTest

/// P2 (`2026-09-10-shared-professional-inspector-catalog.md` §6): all 8
/// shipped languages must declare exactly the same `Localizable.strings` key
/// set (AGENTS.md: "所有使用者文字接入現有八語 localization，至少驗證中英文內容與
/// 全語系 key parity"). This is the first automated key-parity check in this
/// repository -- prior to this task the 8 files happened to agree by
/// convention, with nothing enforcing it. `en`/`zh-Hant` values are also
/// checked for the P2-added keys specifically, so a lazy passthrough
/// (English text copied into a non-English file) is caught, not just a
/// missing key.
final class LocalizationKeyParityContractTests: XCTestCase {
    private static let languages = ["en", "zh-Hant", "zh-Hans", "ja", "ko", "es", "fr", "de"]

    private static let repositoryRootURL: URL = {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // LocalizationKeyParityContractTests.swift
            .deletingLastPathComponent() // LumaHarborAppTests
            .deletingLastPathComponent() // Tests
    }()

    private static func tableURL(for language: String) -> URL {
        Self.repositoryRootURL
            .appendingPathComponent("Sources/Localization/Resources/\(language).lproj/Localizable.strings")
    }

    private static func keys(for language: String) throws -> [String: String] {
        let data = try Data(contentsOf: tableURL(for: language))
        var format = PropertyListSerialization.PropertyListFormat.openStep
        let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: &format)
        guard let table = plist as? [String: String] else {
            throw NSError(domain: "LocalizationKeyParityContractTests", code: 1)
        }
        return table
    }

    func testEveryLanguageFileParsesAsAValidStringsTable() throws {
        for language in Self.languages {
            let table = try Self.keys(for: language)
            XCTAssertFalse(table.isEmpty, "\(language).lproj/Localizable.strings must not be empty")
        }
    }

    func testEveryLanguageFileHasUniqueLocalizationKeys() throws {
        let keySyntax = try NSRegularExpression(pattern: #"^\s*("(?:\\.|[^"\\])*")\s*="#)
        for language in Self.languages {
            let source = try String(contentsOf: Self.tableURL(for: language), encoding: .utf8)
            var seen = Set<String>()
            let lines = source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            for (offset, entry) in lines.enumerated() {
                let line = String(entry)
                let range = NSRange(line.startIndex..<line.endIndex, in: line)
                guard let match = keySyntax.firstMatch(in: line, range: range) else { continue }
                let keyRange = try XCTUnwrap(Range(match.range(at: 1), in: line))
                // Decode the quoted key on its own so escaped spellings compare as the same key.
                let encoded = Data("(\(line[keyRange]))".utf8)
                let parsed = try PropertyListSerialization.propertyList(from: encoded, format: nil)
                let key = try XCTUnwrap((parsed as? [String])?.first)
                XCTAssertTrue(seen.insert(key).inserted, "\(language).lproj:\(offset + 1) repeats key \(key)")
            }
            XCTAssertFalse(seen.isEmpty, "\(language).lproj has no parsed localization keys")
        }
    }

    func testAllEightLanguagesDeclareTheExactSameKeySet() throws {
        let englishKeys = Set(try Self.keys(for: "en").keys)
        for language in Self.languages where language != "en" {
            let keys = Set(try Self.keys(for: language).keys)
            let missing = englishKeys.subtracting(keys)
            let extra = keys.subtracting(englishKeys)
            XCTAssertTrue(missing.isEmpty, "\(language).lproj is missing keys: \(missing.sorted())")
            XCTAssertTrue(extra.isEmpty, "\(language).lproj has extra keys not in en.lproj: \(extra.sorted())")
        }
    }

    func testEveryLocalizationLiteralExistsInAllEightLanguages() throws {
        let files = FileManager.default
        let literalCall = try NSRegularExpression(pattern: ##"""
        \bL10n\s*\.\s*t\s*\(\s*(?<hashes>\#*)(?<quotes>(?>"""|"))
        (?<key>(?:\\\k<hashes>(?:u\{[0-9a-fA-F]+\}|[^\s(]|[ \t]*\r?\n)|(?!\k<quotes>\k<hashes>|\\\k<hashes>)[\s\S])*+)
        \k<quotes>\k<hashes>\s*\)
        """##, options: .allowCommentsAndWhitespace)
        var locations: [String: String] = [:]

        for directory in ["Sources", "Apps"] {
            let root = Self.repositoryRootURL.appendingPathComponent(directory, isDirectory: true)
            let entries = try files.contentsOfDirectory(atPath: root.path)
            XCTAssertFalse(entries.isEmpty, "\(directory) must contain app sources")
            var enumerationError: Error?
            let enumerator = try XCTUnwrap(files.enumerator(
                at: root, includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles],
                errorHandler: { _, error in
                    enumerationError = error
                    return false
                }
            ))

            var literalCount = 0
            for case let file as URL in enumerator where file.pathExtension == "swift" {
                let source = try String(contentsOf: file, encoding: .utf8)
                let range = NSRange(source.startIndex..<source.endIndex, in: source)
                for match in literalCall.matches(in: source, range: range) {
                    let keyRange = try XCTUnwrap(Range(match.range(withName: "key"), in: source))
                    let hashesRange = try XCTUnwrap(Range(match.range(withName: "hashes"), in: source))
                    let key = try Self.decodeLiteral(
                        source[keyRange], hashes: source[hashesRange],
                        multiline: match.range(withName: "quotes").length == 3
                    )
                    locations[key] = String(file.path.dropFirst(Self.repositoryRootURL.path.count + 1))
                    literalCount += 1
                }
            }
            if let enumerationError { throw enumerationError }
            XCTAssertGreaterThan(literalCount, 0, "\(directory) did not contribute any L10n.t literal keys")
        }

        for language in Self.languages {
            let table = try Self.keys(for: language)
            let missing = locations.keys.sorted().filter { table[$0] == nil }
            let details = missing.map { "\($0) [\(locations[$0, default: ""])]" }
            XCTAssertTrue(missing.isEmpty, "\(language).lproj is missing \(missing.count) source keys:\n\(details.joined(separator: "\n"))")
        }
    }

    // Swift raw strings use the same hashes in their delimiters and escapes.
    // Interpolated arguments are dynamic and are excluded by the call pattern.
    private static func decodeLiteral(_ literal: Substring, hashes: Substring, multiline: Bool) throws -> String {
        var body = String(literal)
        if multiline {
            let lines = literal.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            let indent = lines.last?.count ?? 0
            body = lines.dropFirst().dropLast().map { $0.dropFirst(indent) }.joined(separator: "\n")
        }
        guard body.contains("\\") else { return body }

        let escapePrefix = NSRegularExpression.escapedPattern(for: "\\\(hashes)")
        let escapes = try NSRegularExpression(pattern: escapePrefix + #"(u\{([0-9a-fA-F]+)\}|[ \t]*\r?\n|.)"#)
        let key = NSMutableString(string: body)
        let range = NSRange(body.startIndex..<body.endIndex, in: body)
        for match in escapes.matches(in: body, range: range).reversed() {
            let escapeRange = try XCTUnwrap(Range(match.range(at: 1), in: body))
            let replacement: String
            switch body[escapeRange] {
            case "0": replacement = "\0"
            case "n": replacement = "\n"
            case "r": replacement = "\r"
            case "t": replacement = "\t"
            case "\"", "'", "\\": replacement = String(body[escapeRange])
            case _ where body[escapeRange].last?.isNewline == true: replacement = ""
            default:
                let hexRange = try XCTUnwrap(Range(match.range(at: 2), in: body), "Invalid Swift literal escape")
                let value = try XCTUnwrap(UInt32(body[hexRange], radix: 16))
                replacement = String(try XCTUnwrap(Unicode.Scalar(value)))
            }
            key.replaceCharacters(in: match.range, with: replacement)
        }
        return key as String
    }

    func testSaveStateTitleUsesTraditionalChinese() throws {
        XCTAssertEqual(try Self.keys(for: "zh-Hant")["Save State"], "儲存狀態")
    }

    func testMacAndIPadAppBundlesDeclareEveryResourceLanguage() throws {
        let root = Self.repositoryRootURL
        let resources = root.appendingPathComponent("Sources/Localization/Resources")
        let languages = Set(try FileManager.default.contentsOfDirectory(
            at: resources,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: .skipsHiddenFiles
        ).filter {
            $0.pathExtension == "lproj" && (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }.map { $0.deletingPathExtension().lastPathComponent })
        XCTAssertFalse(languages.isEmpty)

        let mac = try propertyList(at: root.appendingPathComponent("Resources/Info.plist"))
        XCTAssertEqual(Set(mac["CFBundleLocalizations"] as? [String] ?? []), languages, "Mac App")

        let apps = root.appendingPathComponent("Apps")
        let project = try propertyList(at: apps.appendingPathComponent("LumaHarborPad.xcodeproj/project.pbxproj"))
        let objects = try XCTUnwrap(project["objects"] as? [String: [String: Any]])
        let projectID = try XCTUnwrap(project["rootObject"] as? String)
        let projectSettings = try XCTUnwrap(objects[projectID])
        let knownRegions = Set(projectSettings["knownRegions"] as? [String] ?? [])
        XCTAssertTrue(languages.isSubset(of: knownRegions), "iPad project is missing knownRegions: \(languages.subtracting(knownRegions).sorted())")

        let target = try XCTUnwrap(objects.values.first {
            $0["isa"] as? String == "PBXNativeTarget" && $0["name"] as? String == "LumaHarborPad"
        })
        let configurationListID = try XCTUnwrap(target["buildConfigurationList"] as? String)
        let configurationIDs = try XCTUnwrap(objects[configurationListID]?["buildConfigurations"] as? [String])
        XCTAssertFalse(configurationIDs.isEmpty)
        for id in configurationIDs {
            let configuration = try XCTUnwrap(objects[id])
            let name = try XCTUnwrap(configuration["name"] as? String)
            guard let plistPath = (configuration["buildSettings"] as? [String: Any])?["INFOPLIST_FILE"] as? String else {
                XCTFail("iPad \(name) target needs an Info.plist input declaring CFBundleLocalizations")
                continue
            }
            let ipad = try propertyList(at: apps.appendingPathComponent(plistPath))
            XCTAssertEqual(Set(ipad["CFBundleLocalizations"] as? [String] ?? []), languages, "iPad \(name) App")
        }
    }

    private func propertyList(at url: URL) throws -> [String: Any] {
        let parsed = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        return try XCTUnwrap(parsed as? [String: Any])
    }

    func testNoLanguageHasAnEmptyValueForAnyKey() throws {
        for language in Self.languages {
            let table = try Self.keys(for: language)
            for (key, value) in table {
                XCTAssertFalse(value.isEmpty, "\(language).lproj key \"\(key)\" has an empty value")
            }
        }
    }

    // MARK: - P2-added keys: present, non-empty, and (en/zh-Hant) not a lazy passthrough

    private static let p2Keys = [
        "Search Adjustments", "Clear Search", "No matching tools",
        "Add to Favorites", "Remove from Favorites",
        "Pin Section", "Unpin Section",
        "Reset Adjust", "Reset Geometry", "Reset Local Adjustments",
    ]

    private static let rawDiagnosticsKeys = [
        "Render Diagnostics", "Rendering Mode", "LumaHarbor Native",
        "Lightroom-compatible v1", "White Balance", "As Shot", "Adjusted",
        "Requested Camera Profile", "Resolved Profile", "Decoder", "Metadata",
        "Profile Preserved, Not Applied", "Approximate fallback", "Fallback", "None",
    ]

    func testRawRenderDiagnosticsKeysExistInEveryLanguage() throws {
        for language in Self.languages {
            let table = try Self.keys(for: language)
            for key in Self.rawDiagnosticsKeys {
                XCTAssertNotNil(
                    table[key],
                    "\(language).lproj is missing RAW diagnostics key \"\(key)\""
                )
            }
            if language != "en" {
                XCTAssertNotEqual(table["Decoder"], "Decoder", "\(language) must translate Decoder")
            }
        }
        XCTAssertEqual(try Self.keys(for: "zh-Hant")["Decoder"], "解碼器")
        XCTAssertEqual(try Self.keys(for: "fr")["Decoder"], "Décodeur")
    }

    func testP2KeysExistInEveryLanguage() throws {
        for language in Self.languages {
            let table = try Self.keys(for: language)
            for key in Self.p2Keys {
                XCTAssertNotNil(table[key], "\(language).lproj is missing P2 key \"\(key)\"")
            }
        }
    }

    func testP2KeysHaveManuallyTranslatedTraditionalChineseValues() throws {
        let english = try Self.keys(for: "en")
        let traditionalChinese = try Self.keys(for: "zh-Hant")
        for key in Self.p2Keys {
            let englishValue = english[key]
            let chineseValue = traditionalChinese[key]
            XCTAssertNotEqual(
                chineseValue, englishValue,
                "zh-Hant value for \"\(key)\" must be a real translation, not the English text copied through"
            )
        }
    }
}
