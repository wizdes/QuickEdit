import AppKit
import UniformTypeIdentifiers
import XCTest
@testable import QuickEdit

/// The Save panel's ".txt" checkbox (first UI test run, 2026-10-24: "plain"
/// was saved without ".txt" while the box was on).
@MainActor
final class PlainTextExtensionPanelTests: XCTestCase {
    func testBareNameGetsTxtOnlyWhenTheBoxIsOn() {
        XCTAssertEqual(PlainTextExtensionPanelDelegate.filename("plain", addsTxt: true), "plain.txt")
        XCTAssertEqual(PlainTextExtensionPanelDelegate.filename("plain", addsTxt: false), "plain")
        XCTAssertEqual(PlainTextExtensionPanelDelegate.filename("x.md", addsTxt: true), "x.md")
        XCTAssertEqual(PlainTextExtensionPanelDelegate.filename("notes.txt", addsTxt: true), "notes.txt")
        XCTAssertEqual(PlainTextExtensionPanelDelegate.filename("", addsTxt: true), "")
    }

    /// X10: a typed extension that the system does not know is not an
    /// extension for this purpose: "Meeting 3.5" and "notes 2026.12.09" get
    /// ".txt"; a known type such as "notes.md" keeps its own.
    func testUnknownDottedNamesGetTxtAndKnownTypesKeepTheirs() {
        XCTAssertEqual(PlainTextExtensionPanelDelegate.filename("Meeting 3.5", addsTxt: true), "Meeting 3.5.txt")
        XCTAssertEqual(PlainTextExtensionPanelDelegate.filename("notes 2026.12.09", addsTxt: true), "notes 2026.12.09.txt")
        XCTAssertEqual(PlainTextExtensionPanelDelegate.filename("notes.md", addsTxt: true), "notes.md")
        XCTAssertEqual(PlainTextExtensionPanelDelegate.filename("Meeting 3.5", addsTxt: false), "Meeting 3.5")
    }

    /// X9: Save As of README.md keeps ".md" in the name field, and so does
    /// the box being on or off.
    func testSaveAsKeepsTheFileExtensionInTheName() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("QuickEditExt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["README.md", "data.json"] {
            let url = folder.appendingPathComponent(name)
            try Data("x\n".utf8).write(to: url)
            let document = try TextDocument(contentsOf: url, ofType: TextDocument.plainTextType)
            document.makeWindowControllers()
            let panel = NSSavePanel()
            XCTAssertTrue(document.prepareSavePanel(panel))
            XCTAssertEqual(panel.nameFieldStringValue, name, "Save As must propose the file's own name")
            document.updateChangeCount(.changeCleared)
            document.close()
        }
    }

    func testDelegateOnARealPanel() throws {
        let panel = NSSavePanel()
        PlainTextExtensionPanelDelegate.install(on: panel)
        let delegate = try XCTUnwrap(panel.delegate as? PlainTextExtensionPanelDelegate, "no delegate installed")

        panel.allowedContentTypes = [.plainText] // the box on
        panel.allowsOtherFileTypes = true
        XCTAssertEqual(delegate.panel(panel, userEnteredFilename: "plain", confirmed: true), "plain.txt")
        XCTAssertEqual(delegate.panel(panel, userEnteredFilename: "plain", confirmed: false), "plain",
                       "the name changes only when the user presses Save")
        XCTAssertEqual(delegate.panel(panel, userEnteredFilename: "x.md", confirmed: true), "x.md")

        panel.allowedContentTypes = [] // the box off
        panel.allowsOtherFileTypes = false
        XCTAssertEqual(delegate.panel(panel, userEnteredFilename: "bare", confirmed: true), "bare")
    }
}
