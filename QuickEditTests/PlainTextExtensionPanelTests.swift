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

    // MARK: Round 2 (R2F1, R2F7, R2F8)

    /// R2F1: a typed name with an extension the system does not declare
    /// (conf, rs, go, env, tex) keeps its name through the delegate the
    /// panel calls, with the ".txt" box on. A dotfile keeps its name too.
    func testR2F1DeclaredAndUndeclaredExtensionsKeepTheirNames() throws {
        let panel = NSSavePanel()
        PlainTextExtensionPanelDelegate.install(on: panel)
        let delegate = try XCTUnwrap(panel.delegate as? PlainTextExtensionPanelDelegate, "no delegate installed")
        panel.allowedContentTypes = [.plainText] // the box on
        panel.allowsOtherFileTypes = true
        for name in ["app.conf", "main.rs", "x.go", "prod.env", "paper.tex", ".env.local", ".gitignore"] {
            XCTAssertEqual(delegate.panel(panel, userEnteredFilename: name, confirmed: true), name,
                           "\(name) keeps its name with the box on")
        }
        XCTAssertEqual(delegate.panel(panel, userEnteredFilename: "Meeting 3.5", confirmed: true), "Meeting 3.5.txt")
        XCTAssertEqual(delegate.panel(panel, userEnteredFilename: "notes 2026.12.09", confirmed: true),
                       "notes 2026.12.09.txt")
        XCTAssertEqual(delegate.panel(panel, userEnteredFilename: "bare", confirmed: true), "bare.txt")
    }

    /// R2F8: Save As of an extension-less file keeps the bare name, with
    /// the box on, when the name is the file's own name.
    func testR2F8ExtensionlessNameStaysBareWhenItIsTheFilesOwnName() throws {
        let panel = NSSavePanel()
        PlainTextExtensionPanelDelegate.install(on: panel, keeping: "Makefile")
        let delegate = try XCTUnwrap(panel.delegate as? PlainTextExtensionPanelDelegate, "no delegate installed")
        panel.allowedContentTypes = [.plainText]
        panel.allowsOtherFileTypes = true
        XCTAssertEqual(delegate.panel(panel, userEnteredFilename: "Makefile", confirmed: true), "Makefile")
        XCTAssertEqual(delegate.panel(panel, userEnteredFilename: "Other", confirmed: true), "Other.txt")
    }

    /// R2F7: the save in place and autosave never get a name extension; Save
    /// As of an untitled document gets ".txt". If `.saveOperation` returned
    /// "txt", a file such as app.conf would be renamed on Save.
    func testR2F7SaveInPlaceNeverAddsAnExtension() {
        let document = TextDocument()
        XCTAssertNil(document.fileNameExtension(forType: TextDocument.plainTextType, saveOperation: .saveOperation))
        XCTAssertNil(document.fileNameExtension(forType: TextDocument.plainTextType, saveOperation: .autosaveInPlaceOperation))
        XCTAssertEqual(document.fileNameExtension(forType: TextDocument.plainTextType, saveOperation: .saveAsOperation), "txt")
    }

    /// R2F8: Duplicate keeps the source's extension for the first save of
    /// the copy ("README copy.md", not "README copy.txt"); an extension-less
    /// source gives a bare name.
    func testR2F8DuplicateKeepsTheSourceExtension() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("QuickEditDup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let readme = folder.appendingPathComponent("README.md")
        try Data("x\n".utf8).write(to: readme)
        let source = try TextDocument(contentsOf: readme, ofType: TextDocument.plainTextType)
        let copy = try XCTUnwrap(try source.duplicate() as? TextDocument)
        XCTAssertEqual(copy.fileNameExtension(forType: TextDocument.plainTextType, saveOperation: .saveAsOperation), "md")

        let makefile = folder.appendingPathComponent("Makefile")
        try Data("all:\n".utf8).write(to: makefile)
        let bare = try TextDocument(contentsOf: makefile, ofType: TextDocument.plainTextType)
        let bareCopy = try XCTUnwrap(try bare.duplicate() as? TextDocument)
        XCTAssertNil(bareCopy.fileNameExtension(forType: TextDocument.plainTextType, saveOperation: .saveAsOperation))
        // The box on: the panel keeps the copy's bare name.
        let name = try XCTUnwrap(bareCopy.displayName)
        let panel = NSSavePanel()
        XCTAssertTrue(bareCopy.prepareSavePanel(panel))
        panel.allowedContentTypes = [.plainText]
        let delegate = try XCTUnwrap(panel.delegate as? PlainTextExtensionPanelDelegate, "no delegate installed")
        XCTAssertEqual(delegate.panel(panel, userEnteredFilename: name, confirmed: true), name)

        for document in [copy, source, bareCopy, bare] {
            document.updateChangeCount(.changeCleared)
            document.close()
        }
    }
}
