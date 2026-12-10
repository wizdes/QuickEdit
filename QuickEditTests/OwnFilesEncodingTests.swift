import AppKit
import XCTest
@testable import QuickEdit

/// QuickEdit's own files (autosaved copies and Duplicate copies) keep the
/// encoding they were written in, whatever the Settings "Opening files"
/// default says; the default still applies to every other file. Also: a
/// negative `PlainTextEncoding` default acts as Automatic and does not trap.
@MainActor
final class OwnFilesEncodingTests: XCTestCase {
    private var folder: URL!
    /// A folder inside AppKit's autosave folder, removed after each test.
    private var autosaveFolder: URL!
    private var documents: [TextDocument] = []
    /// A defaults suite of this test's own (M6 review row 14).
    private var saved: SavedSettings!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("QuickEditOwnFilesTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        autosaveFolder = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent("Library/Autosave Information/QuickEditOwnFilesTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: autosaveFolder, withIntermediateDirectories: true)
        saved = SavedSettings()
        TextDocument.testHooks.withLock { $0 = .init() }
    }

    override func tearDown() async throws {
        for document in documents {
            document.updateChangeCount(.changeCleared)
            document.close()
        }
        documents = []
        saved.restore()
        TextDocument.testHooks.withLock { $0 = .init() }
        if let folder { try FileManager.default.removeItem(at: folder) }
        if let autosaveFolder { try FileManager.default.removeItem(at: autosaveFolder) }
    }

    private func file(in directory: URL, _ name: String, _ bytes: [UInt8]) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try Data(bytes).write(to: url)
        return url
    }

    private func open(_ url: URL) throws -> TextDocument {
        let document = try TextDocument(contentsOf: url, ofType: TextDocument.plainTextType)
        documents.append(document)
        return document
    }

    private func setDefault(_ encoding: String.Encoding) {
        Defaults.store.set(Int(encoding.rawValue), forKey: DefaultsKey.plainTextEncoding.rawValue)
    }

    // MARK: Bug 1: an autosaved copy keeps its own encoding

    /// Scenario A: an untitled window with 日本語 in UTF-8, autosaved, then
    /// restored at launch with the Opening files default set to Shift JIS.
    func testAutosavedCopyKeepsItsUTF8TagOverTheDefault() throws {
        setDefault(.shiftJIS)
        let url = try file(in: autosaveFolder, "Unsaved.txt", Array("日本語\n".utf8))
        try PlainTextIO.writeAttribute(for: .utf8, to: url)
        let document = try open(url)
        XCTAssertEqual(document.format.encoding, .utf8)
        XCTAssertEqual(document.textStorage.string, "日本語\n")
    }

    /// Scenario B: File > Duplicate of a UTF-8 "café" with the Opening
    /// files default set to Windows Latin 1: the copy reads "café", not
    /// "cafÃ©". Duplicate writes its copy into AppKit's temporary autosave
    /// folder and reads it back from there.
    func testDuplicateKeepsTheSourceEncodingOverTheDefault() throws {
        let url = try file(in: folder, "cafe.txt", Array("café\n".utf8))
        try PlainTextIO.writeAttribute(for: .utf8, to: url)
        setDefault(.windowsCP1252)
        // The source is a UTF-8 document: the Open panel said Automatic, so
        // the default does not apply to it (as for a file typed in UTF-8).
        DocumentController.setOpenPanelEncoding(nil, for: [url])
        let source = try open(url)
        XCTAssertEqual(source.format.encoding, .utf8)
        XCTAssertEqual(source.textStorage.string, "café\n")
        let copy = try XCTUnwrap(try source.duplicate() as? TextDocument)
        documents.append(copy)
        XCTAssertEqual(copy.textStorage.string, "café\n")
        XCTAssertEqual(copy.format.encoding, .utf8)
    }

    // MARK: The default still applies to other files

    /// A file in the temporary folder is not one of QuickEdit's own
    /// (the sandboxed test host cannot write outside its container, and
    /// the container's temporary folder is not an autosave folder), so the
    /// default decides, as before.
    func testOtherFilesStillUseTheDefault() throws {
        setDefault(.windowsCP1252)
        let url = try file(in: folder, "other.txt", Array("café".utf8))
        let document = try open(url)
        XCTAssertEqual(document.format.encoding, .windowsCP1252)
        XCTAssertEqual(document.textStorage.string, "cafÃ©")
    }

    // MARK: Bug 2: a negative default acts as Automatic

    func testNegativeDefaultActsAsAutomaticAndDoesNotTrap() throws {
        Defaults.store.set(-1, forKey: DefaultsKey.plainTextEncoding.rawValue)
        XCTAssertNil(TextDocument.defaultOpenEncoding())
        let url = try file(in: folder, "latin.txt", [0x63, 0x61, 0x66, 0xE9])
        let expected = try PlainTextIO.decode(Data([0x63, 0x61, 0x66, 0xE9]), url: nil, preferred: nil)
        let document = try open(url)
        XCTAssertEqual(document.format.encoding, expected.format.encoding)
        XCTAssertEqual(document.textStorage.string, expected.text)
    }

    func testNegativeWriteDefaultSuggestsUTF8AndDoesNotTrap() throws {
        Defaults.store.set(-1, forKey: DefaultsKey.plainTextEncodingForWrite.rawValue)
        let document = try TextDocument(contentsOf: try file(in: folder, "w.txt", Array("x".utf8)),
                                        ofType: TextDocument.plainTextType)
        documents.append(document)
        XCTAssertEqual(document.suggestedSaveEncoding(), .utf8)
    }
}
