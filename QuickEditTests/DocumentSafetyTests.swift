import AppKit
import XCTest
@testable import QuickEdit

/// Data safety fixes from the App Store audit (docs/reviews/appstore-audit,
/// report 5 D4 D5 D7 D8 D9 and report 4 X5 X10), each test written to fail
/// before its fix.
@MainActor
final class DocumentSafetyTests: XCTestCase {
    private var folder: URL!
    private let type = TextDocument.plainTextType
    private var savedLargeThreshold = TextDocument.largeFileThreshold
    private var savedNonUTF8Limit = PlainTextIO.nonUTF8Limit

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("QuickEditSafety-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        savedLargeThreshold = TextDocument.largeFileThreshold
        savedNonUTF8Limit = PlainTextIO.nonUTF8Limit
        closeAllDocuments()
    }

    override func tearDown() async throws {
        TextDocument.largeFileThreshold = savedLargeThreshold
        PlainTextIO.nonUTF8Limit = savedNonUTF8Limit
        TextDocument.fitChecks = 0
        TextDocument.testHooks.withLock { $0 = .init() }
        closeAllDocuments()
        if let folder { try FileManager.default.removeItem(at: folder) }
    }

    private func closeAllDocuments() {
        for document in NSDocumentController.shared.documents {
            document.updateChangeCount(.changeCleared)
            document.close()
        }
    }

    private func file(_ name: String, _ bytes: [UInt8]) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(bytes).write(to: url)
        return url
    }

    private func waitFor(_ timeout: TimeInterval, _ condition: () -> Bool) async throws -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { return false }
            try await Task.sleep(for: .milliseconds(20))
        }
        return true
    }

    // MARK: D4: a failed reload keeps the old modification date

    /// The file was changed by another app to bytes that do not fit the
    /// UTF-8 tag. The reload fails; the document's modification date must
    /// stay at the old date, so the next save asks about the other app's
    /// version instead of writing over it.
    func testFailedReloadKeepsTheOldModificationDate() async throws {
        let url = try file("d4.txt", Array("utf8 text\n".utf8))
        DocumentController.setOpenPanelEncoding(.utf8, for: [url]) // opened as UTF-8 explicitly
        let document = try TextDocument(contentsOf: url, ofType: type)
        document.makeWindowControllers()
        let presenter = EncodingDocumentTests.FakePresenter()
        document.alertPresenter = presenter
        let before = try XCTUnwrap(document.fileModificationDate)

        try Data([0x62, 0x61, 0x64, 0xFF, 0x0A]).write(to: url) // "bad" then a byte UTF-8 cannot hold
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 3600)],
                                              ofItemAtPath: url.path)
        document.reloadAfterOutsideChange()
        let shown = try await waitFor(5) { presenter.reloadErrors.count == 1 }
        XCTAssertTrue(shown, "the reload error was not shown")
        XCTAssertEqual(document.textStorage.string, "utf8 text\n", "the old text stays")
        XCTAssertEqual(document.fileModificationDate, before,
                       "a failed reload must keep the old date, or the next save overwrites the other app's file")
        document.updateChangeCount(.changeCleared)
    }

    // MARK: D5: an untitled legacy-encoding document can still autosave

    /// Duplicate of a Windows Latin 1 file: an emoji typed after it does not
    /// fit the encoding. The autosave copy is written as UTF-8 and decodes
    /// back to the same text; the document keeps its encoding.
    func testUntitledLegacyDocumentAutosavesACopyAsUTF8() throws {
        let document = TextDocument()
        document.makeWindowControllers()
        document.format = .init(encoding: .windowsCP1252, hasBOM: false, lineEnding: .lf)
        document.textStorage.replaceCharacters(in: NSRange(location: 0, length: 0), with: "caf\u{E9}\u{1F600}")
        let copy = folder.appendingPathComponent("autosave-copy.txt")
        try document.write(to: copy, ofType: type, for: .autosaveElsewhereOperation, originalContentsURL: nil)
        let data = try Data(contentsOf: copy)
        XCTAssertEqual(try PlainTextIO.decode(data, url: copy).text, "caf\u{E9}\u{1F600}")
        XCTAssertEqual(document.format.encoding, .windowsCP1252, "the chosen encoding stays for real saves")
    }

    // MARK: D8 / X5: the lossy-overwrite alert

    func testLossyAlertSaysWhatSavingDoes() {
        let alert = SheetAlertPresenter.lossyAlert()
        XCTAssertEqual(alert.informativeText,
                       "Saving may change bytes in this file that QuickEdit could not keep exactly.")
    }

    /// A file read with bytes that could not be decoded (lossy), saved to a
    /// different file, is no longer the lossy file: the flag goes for Save As.
    /// Save To keeps the document on the lossy file, so the flag stays (R2F5).
    func testSaveToANewURLClearsTheLossyFlag() async throws {
        for operation in [NSDocument.SaveOperationType.saveAsOperation, .saveToOperation] {
            let document = try lossyDocument()
            XCTAssertTrue(document.loadedLossily)
            let target = folder.appendingPathComponent("copy-\(operation.rawValue).txt")
            let error: Error? = await withCheckedContinuation { continuation in
                document.save(to: target, ofType: type, for: operation) { continuation.resume(returning: $0) }
            }
            XCTAssertNil(error)
            if operation == .saveAsOperation {
                XCTAssertFalse(document.loadedLossily, "after Save As to a new file the flag must be cleared")
            } else {
                XCTAssertTrue(document.loadedLossily, "after Save To the document still shows the lossy file: the flag stays")
            }
        }
    }

    // MARK: R2F4: over the 512 MB limit only UTF-8 is accepted

    /// Over the limit, a file decoded by a preferred or tagged non-UTF-8
    /// encoding is refused; UTF-8 (preferred) is still accepted. The limit is
    /// lowered so the test holds a few bytes.
    func testR2F4OverTheLimitOnlyUTF8IsAccepted() throws {
        PlainTextIO.nonUTF8Limit = 4
        // Valid UTF-8 (so the old check let it through) that a Latin 1 or
        // Windows Latin 1 decode would also accept: "cafÃ©" in its UTF-8 bytes.
        let bytes: [UInt8] = Array("caf\u{E9}\n".utf8) // 6 bytes: 63 61 66 C3 A9 0A
        XCTAssertThrowsError(try PlainTextIO.decodeInPlace(Data(bytes), preferred: .windowsCP1252),
                             "a preferred Windows Latin 1 over the limit must be refused")
        let tagged = try file("r2f4-tagged-\(UUID().uuidString).txt", bytes)
        try PlainTextIO.writeAttribute(for: .isoLatin1, to: tagged)
        XCTAssertThrowsError(try PlainTextIO.decodeInPlace(Data(bytes), url: tagged),
                             "a Latin 1 tag over the limit must be refused")
        XCTAssertNoThrow(try PlainTextIO.decodeInPlace(Data(bytes), preferred: .utf8),
                         "UTF-8 over the limit is still accepted")
    }

    /// The lossy file as read: the bytes "a", an undefined CP1252 byte, "b".
    private func lossyDocument() throws -> TextDocument {
        TextDocument.testHooks.withLock { $0.fallbackEncoding = .windowsCP1252 }
        let url = try file("lossy-\(UUID().uuidString).txt", [0x61, 0x81, 0x62])
        let document = try TextDocument(contentsOf: url, ofType: type)
        TextDocument.testHooks.withLock { $0.fallbackEncoding = nil }
        return document
    }

    // MARK: D7 / X15: a large non-UTF-8 file is refused, not decoded

    func testLargeNonUTF8FileIsRefusedWithAClearError() throws {
        PlainTextIO.nonUTF8Limit = 4
        let latin1: [UInt8] = [0x63, 0x61, 0x66, 0xE9, 0x0A] // "caf" + e-acute, 5 bytes, not UTF-8
        do {
            _ = try PlainTextIO.decodeInPlace(Data(latin1), url: nil, preferred: nil, fallback: .windowsCP1252)
            XCTFail("a non-UTF-8 file over the limit must not be decoded")
        } catch {
            let nsError = error as NSError
            XCTAssertEqual(nsError.localizedDescription, "This file is too large to open unless it is UTF-8 text.")
            XCTAssertEqual(nsError.localizedRecoverySuggestion,
                           "QuickEdit opens files over 512 MB only when they are UTF-8.")
        }
    }

    /// UTF-8 text asked for in another encoding (the Settings default) is
    /// refused with a message that names that encoding and says how to open it.
    func testLargeUTF8FileAskedForInLatin1SaysHowToOpenIt() throws {
        PlainTextIO.nonUTF8Limit = 4
        let utf8 = Data("caf\u{E9}\n".utf8)
        XCTAssertThrowsError(try PlainTextIO.decodeInPlace(utf8, url: nil, preferred: .windowsCP1252, fallback: .windowsCP1252)) { error in
            let ns = error as NSError
            XCTAssertTrue(ns.localizedDescription.contains(String.localizedName(of: .windowsCP1252)), ns.localizedDescription)
            XCTAssertTrue((ns.localizedRecoverySuggestion ?? "").contains("Automatic"), ns.localizedRecoverySuggestion ?? "")
        }
    }

    func testLargeUTF8FileStillOpens() throws {
        PlainTextIO.nonUTF8Limit = 4
        let utf8 = Data("caf\u{E9}\n".utf8) // 6 bytes, over the limit, valid UTF-8
        let decoded = try PlainTextIO.decodeInPlace(utf8, url: nil, preferred: nil, fallback: .windowsCP1252)
        XCTAssertEqual(decoded.format.encoding, .utf8)
    }

    func testSmallNonUTF8FileStillDecodes() throws {
        PlainTextIO.nonUTF8Limit = 1_000
        let decoded = try PlainTextIO.decodeInPlace(Data([0x63, 0x61, 0x66, 0xE9]), url: nil,
                                                    preferred: nil, fallback: .windowsCP1252)
        XCTAssertEqual(decoded.format.encoding, .windowsCP1252)
    }

    // MARK: K7: the Save panel does not copy a large text

    /// Opening Save As on a large editable text must not run the encoding
    /// checks on it (each one copies the whole text on the main thread).
    func testLargeTextIsNotCheckedWhenTheSavePanelOpens() throws {
        let url = try file("big.txt", Array("hello world, this is a plain text file\n".utf8))
        let document = try TextDocument(contentsOf: url, ofType: type)
        document.makeWindowControllers()
        TextDocument.largeFileThreshold = 10 // this text is now "large"
        TextDocument.fitChecks = 0
        let panel = NSSavePanel()
        XCTAssertTrue(document.prepareSavePanel(panel))
        XCTAssertEqual(TextDocument.fitChecks, 0, "a large text must not be checked for each encoding")
    }

    func testSmallTextIsCheckedWhenTheSavePanelOpens() throws {
        let url = try file("small.txt", Array("hello\n".utf8))
        let document = try TextDocument(contentsOf: url, ofType: type)
        document.makeWindowControllers()
        TextDocument.fitChecks = 0
        XCTAssertTrue(document.prepareSavePanel(NSSavePanel()))
        XCTAssertGreaterThan(TextDocument.fitChecks, 0, "the check runs for a small text")
    }
}
