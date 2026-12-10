import AppKit
import XCTest
@testable import QuickEdit

/// M10 n2: About QuickEdit. The standard About panel
/// (`orderFrontStandardAboutPanel:`, MainMenuTests) reads its text from the
/// app bundle: the name, version and build from Info.plist, the copyright
/// from `NSHumanReadableCopyright`, and the credit line from Credits.rtf.
/// The test host is the app, so `Bundle.main` is the built QuickEdit.app.
final class AboutPanelTests: XCTestCase {
    private var info: [String: Any] { Bundle.main.infoDictionary ?? [:] }

    func testNameVersionAndBuildComeFromInfoPlist() {
        XCTAssertEqual(info["CFBundleName"] as? String, "QuickEdit")
        XCTAssertEqual(info["CFBundleShortVersionString"] as? String, "1.3.0")
        let build = info["CFBundleVersion"] as? String ?? ""
        XCTAssertFalse(build.isEmpty, "CFBundleVersion is empty")
        XCTAssertNotNil(Int(build), "CFBundleVersion is not a build number: \(build)")
    }

    /// App Store prep (1.3.0): the privacy manifest ships in the bundle and
    /// declares the required-reason APIs the code uses, and the export
    /// compliance key says the app uses no non-exempt encryption.
    func testPrivacyManifestAndExportComplianceAreInTheBundle() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"),
                                "PrivacyInfo.xcprivacy is not in the app bundle")
        let manifest = try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: Any],
                                     "PrivacyInfo.xcprivacy is not a property list")
        XCTAssertEqual(manifest["NSPrivacyTracking"] as? Bool, false)
        XCTAssertEqual((manifest["NSPrivacyTrackingDomains"] as? [Any])?.count, 0)
        XCTAssertEqual((manifest["NSPrivacyCollectedDataTypes"] as? [Any])?.count, 0)
        let apis = manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]] ?? []
        func reasons(_ category: String) -> [String] {
            apis.first { $0["NSPrivacyAccessedAPIType"] as? String == category }?["NSPrivacyAccessedAPITypeReasons"] as? [String] ?? []
        }
        XCTAssertEqual(reasons("NSPrivacyAccessedAPICategoryUserDefaults"), ["CA92.1"])
        XCTAssertEqual(Set(reasons("NSPrivacyAccessedAPICategoryFileTimestamp")), ["C617.1", "3B52.1"])
        XCTAssertEqual(info["ITSAppUsesNonExemptEncryption"] as? Bool, false)
    }

    func testCopyrightIsYiLi2026() {
        XCTAssertEqual(info["NSHumanReadableCopyright"] as? String, "\u{00A9} 2026 Yi Li")
    }

    func testCreditsHoldTheOneCreditLine() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "Credits", withExtension: "rtf"),
                                "Credits.rtf is not in the app bundle")
        let credits = try NSAttributedString(url: url, options: [:], documentAttributes: nil)
        XCTAssertEqual(credits.string.trimmingCharacters(in: .whitespacesAndNewlines),
                       "A fast plain-text editor for macOS.")
    }
}
