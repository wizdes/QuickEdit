import AppKit
import XCTest
@testable import QuickEdit

/// A file with no extension, or a name like `.gitignore` or `app.conf`, is
/// public.data to the system. It must still open as plain text and save in
/// place under its own name (no Save panel, no "Makefile.txt").
@MainActor
final class SaveInPlaceTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("QuickEditSaveInPlace-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let folder {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            try FileManager.default.removeItem(at: folder)
        }
    }

    private func file(_ name: String, _ text: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    /// Opens `url` the way the app does: typeForContents gives the type, and
    /// the controller's open reads the file and sets its URL.
    private func open(_ url: URL) async throws -> TextDocument {
        let type = try NSDocumentController.shared.typeForContents(of: url)
        XCTAssertEqual(type, TextDocument.plainTextType, "typeForContents must give public.plain-text for \(url.lastPathComponent)")
        let result: (NSDocument?, Error?) = await withCheckedContinuation { continuation in
            NSDocumentController.shared.openDocument(withContentsOf: url, display: false) { document, _, error in
                continuation.resume(returning: (document, error))
            }
        }
        XCTAssertNil(result.1)
        return try XCTUnwrap(result.0 as? TextDocument)
    }

    /// The real NSDocument save operation, to the same URL.
    private func save(_ document: TextDocument, to url: URL) async -> Error? {
        await withCheckedContinuation { continuation in
            document.save(to: url, ofType: TextDocument.plainTextType, for: .saveOperation) { error in
                continuation.resume(returning: error)
            }
        }
    }

    private func roundTrip(_ name: String, _ text: String, edit: String, expected: String) async throws {
        let url = try file(name, text)
        let document = try await open(url)
        defer { document.close() }
        let storage = document.textStorage
        storage.replaceCharacters(in: NSRange(location: storage.length, length: 0), with: edit)
        document.updateChangeCount(.changeDone)
        let error = await save(document, to: url)
        XCTAssertNil(error)
        XCTAssertEqual(String(decoding: try Data(contentsOf: url), as: UTF8.self), expected, "the edit is in \(name)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "\(name) keeps its name")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(name + ".txt").path),
                       "no \(name).txt was made")
    }

    // MARK: Save files with no extension in place

    func testMakefileSavesInPlace() async throws {
        try await roundTrip("Makefile", "all:\n", edit: "\tcc main.c\n", expected: "all:\n\tcc main.c\n")
    }

    func testGitignoreSavesInPlace() async throws {
        try await roundTrip(".gitignore", "build/\n", edit: "*.log\n", expected: "build/\n*.log\n")
    }

    func testConfSavesInPlace() async throws {
        try await roundTrip("app.conf", "port=80\n", edit: "host=local\n", expected: "port=80\nhost=local\n")
    }

    // MARK: Folders keep AppKit's own refusal

    func testFolderDoesNotGetPlainText() throws {
        let subfolder = folder.appendingPathComponent("Sub", isDirectory: true)
        try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: true)
        let type = try NSDocumentController.shared.typeForContents(of: subfolder)
        XCTAssertNotEqual(type, TextDocument.plainTextType, "a folder must not open as plain text")
    }
}
