import PhotoLibraryCore
import SwiftUI
import XCTest
@testable import AdjustmentUI

/// The product was renamed from LumaHarbor to Rinascura (D-082). People see the
/// new name. Everything that finds their library and settings keeps the old one.
final class ProductNameContractTests: XCTestCase {
    private static let repositoryRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func text(_ path: String) throws -> String {
        try String(contentsOf: Self.repositoryRoot.appendingPathComponent(path), encoding: .utf8)
    }

    private func macInfo() throws -> NSDictionary {
        try XCTUnwrap(NSDictionary(contentsOf: Self.repositoryRoot.appendingPathComponent("Resources/Info.plist")))
    }

    func testTheMacAppKeepsItsIdentityUnderTheNewName() throws {
        let info = try macInfo()
        XCTAssertEqual(info["CFBundleName"] as? String, "Rinascura")
        XCTAssertEqual(info["CFBundleDisplayName"] as? String, "Rinascura")
        XCTAssertEqual(info["CFBundleIdentifier"] as? String, "org.lumaharbor.LumaHarbor")
        XCTAssertEqual(info["CFBundleExecutable"] as? String, "LumaHarbor")
        for case let (key as String, value as String) in info where key.hasSuffix("UsageDescription") {
            XCTAssertTrue(value.hasPrefix("Rinascura"), key)
        }
    }

    func testTheIPadAppKeepsItsIdentityUnderTheNewName() throws {
        let project = try text("Apps/LumaHarborPad.xcodeproj/project.pbxproj")
        func count(_ line: String) -> Int { project.components(separatedBy: line).count - 1 }
        // Once for Debug and once for Release.
        XCTAssertEqual(count("INFOPLIST_KEY_CFBundleDisplayName = Rinascura;"), 2)
        XCTAssertEqual(count("PRODUCT_BUNDLE_IDENTIFIER = org.lumaharbor.LumaHarborPad;"), 2)
        XCTAssertEqual(count("PRODUCT_NAME = \"$(TARGET_NAME)\";"), 2)
        XCTAssertEqual(count("NSPhotoLibraryAddUsageDescription = \"Rinascura "), 2)
        XCTAssertTrue(try text("Apps/LumaHarborPad.swiftpm/Package.swift")
            .contains("bundleIdentifier: \"com.unizalin.LumaHarborPad\""))
    }

    func testTheLibraryStaysInItsFolder() throws {
        let locations = try ApplicationSupportLocations.standard()
        XCTAssertEqual(locations.baseURL.lastPathComponent, "LumaHarbor")
        XCTAssertTrue(try text("Apps/LumaHarborPad.swiftpm/Sources/LumaHarborPadApp/PadAppServices.swift")
            .contains("appendingPathComponent(\"LumaHarbor\", isDirectory: true)"))
    }

    func testNoTranslationShowsTheOldName() throws {
        let folder = Self.repositoryRoot.appendingPathComponent("Sources/Localization/Resources")
        let languages = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "lproj" }
        XCTAssertEqual(languages.count, 8)
        for language in languages {
            let table = try String(contentsOf: language.appendingPathComponent("Localizable.strings"), encoding: .utf8)
            XCTAssertFalse(table.contains("LumaHarbor"), language.lastPathComponent)
        }
    }

    func testEveryArtworkLoads() throws {
        for artwork in BrandArtwork.allCases {
            for colorScheme in [ColorScheme.dark, .light] {
                XCTAssertNotNil(artwork.image(for: colorScheme), "\(artwork) \(colorScheme)")
            }
        }
    }

    func testTheVersionComesFromTheAppBundle() throws {
        let info = ["CFBundleShortVersionString": "1.2.3", "CFBundleVersion": "45"]
        XCTAssertTrue(try XCTUnwrap(AboutAppContent.versionText(info)).hasSuffix("1.2.3 (45)"))
        XCTAssertNil(AboutAppContent.versionText([:]))
    }
}
