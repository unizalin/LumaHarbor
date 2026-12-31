import CoreGraphics
import Foundation
import ImageIO
import XCTest

final class AppIconAssetContractTests: XCTestCase {
    private static let repositoryRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    private func url(_ path: String) -> URL {
        Self.repositoryRoot.appendingPathComponent(path)
    }

    private func text(_ path: String) throws -> String {
        try String(contentsOf: url(path), encoding: .utf8)
    }

    func testMasterIconIsOpaque1024SquarePNG() throws {
        let source = try XCTUnwrap(
            CGImageSourceCreateWithURL(url("Resources/AppIcon-1024.png") as CFURL, nil)
        )
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))

        XCTAssertEqual(image.width, 1024)
        XCTAssertEqual(image.height, 1024)

        let alphaBearingModes: [CGImageAlphaInfo] = [
            .premultipliedFirst,
            .premultipliedLast,
            .first,
            .last,
        ]
        XCTAssertFalse(alphaBearingModes.contains(image.alphaInfo))
    }

    /// One document makes the icons of both apps. The system adds the rounded
    /// corners, so the artwork must not have its own.
    func testBothAppsUseTheIconDocument() throws {
        let document = try text("Resources/AppIcon.icon/icon.json")
        XCTAssertTrue(document.contains("symbol.svg"))
        XCTAssertFalse(try text("Resources/AppIcon.icon/Assets/symbol.svg").contains("<rect"))

        let info = try XCTUnwrap(NSDictionary(contentsOf: url("Resources/Info.plist")))
        XCTAssertEqual(info["CFBundleIconFile"] as? String, "AppIcon")
        XCTAssertEqual(info["CFBundleIconName"] as? String, "AppIcon")
        XCTAssertTrue(try text("Scripts/build-app-bundle.sh").contains("Resources/AppIcon.icon"))

        let project = try text("Apps/LumaHarborPad.xcodeproj/project.pbxproj")
        XCTAssertTrue(project.contains("AppIcon.icon in Resources"))
        XCTAssertTrue(project.contains("Assets.xcassets in Resources"))
        XCTAssertTrue(project.contains("ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;"))
    }

    func testIPadProjectDoesNotContainPersonalBundleIdentifier() throws {
        let project = try text("Apps/LumaHarborPad.xcodeproj/project.pbxproj")
        XCTAssertTrue(project.contains("PRODUCT_BUNDLE_IDENTIFIER = org.lumaharbor.LumaHarborPad;"))
        XCTAssertEqual(project.components(separatedBy: "DEVELOPMENT_TEAM = \"\";").count - 1, 2)
    }
}
