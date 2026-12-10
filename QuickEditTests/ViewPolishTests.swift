import AppKit
import XCTest
@testable import QuickEdit

/// M2 view polish (audit reports 2 and 6: U8, U9, K10 to K13).
/// The large-file notes move from the window title to the subtitle; the
/// document map ignores clicks on a background window, is hidden from
/// VoiceOver and keeps its outline under Increase Contrast; zoom lands at
/// once under Reduce Motion; the line-number gutter redraws when its
/// window's backing scale changes.
@MainActor
final class ViewPolishTests: XCTestCase {
    private var saved: SavedSettings!
    private var documents: [NSDocument] = []
    private var folder: URL!
    private var savedLargeThreshold = 0
    private var savedReadOnlyThreshold = 0
    private var savedAnimatesZoom = true
    private var savedReducesMotion: (@MainActor () -> Bool)!

    override func setUp() async throws {
        saved = SavedSettings()
        savedLargeThreshold = TextDocument.largeFileThreshold
        savedReadOnlyThreshold = TextDocument.readOnlyThreshold
        savedAnimatesZoom = ScalingScrollView.animatesZoom
        savedReducesMotion = ScalingScrollView.reducesMotion
        TextDocument.largeFileThreshold = 10
        TextDocument.readOnlyThreshold = 20
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("qe-viewpolish-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        TextDocument.largeFileThreshold = savedLargeThreshold
        TextDocument.readOnlyThreshold = savedReadOnlyThreshold
        ScalingScrollView.animatesZoom = savedAnimatesZoom
        ScalingScrollView.reducesMotion = savedReducesMotion
        IncreaseContrast.override = nil
        for document in documents {
            document.updateChangeCount(.changeCleared)
            document.close()
        }
        documents = []
        try? FileManager.default.removeItem(at: folder)
        saved.restore()
    }

    /// A document window on screen holding `text`, read from a file so the
    /// large-file thresholds apply.
    private func window(_ text: String) throws -> DocumentWindowController {
        let url = folder.appendingPathComponent("text-\(documents.count).txt")
        try Data(text.utf8).write(to: url)
        let document = try TextDocument(contentsOf: url, ofType: TextDocument.plainTextType)
        document.makeWindowControllers()
        documents.append(document)
        let controller = try XCTUnwrap(document.windowControllers.first as? DocumentWindowController)
        controller.window?.orderFront(nil)
        controller.window?.layoutIfNeeded()
        return controller
    }

    /// The colour's components once resolved in `appearance`.
    private func resolved(_ color: NSColor, in appearance: NSAppearance) -> (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        var result: (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) = (0, 0, 0, 0)
        appearance.performAsCurrentDrawingAppearance {
            let plain = color.usingColorSpace(.deviceRGB) ?? color
            result = (plain.redComponent, plain.greenComponent, plain.blueComponent, plain.alphaComponent)
        }
        return result
    }

    // MARK: 1. Large-file notes go to the subtitle, not the title (U8)

    func testLargeFileNoteIsInTheSubtitleAndTheTitleIsTheName() throws {
        let controller = try window(String(repeating: "x", count: 14) + "\n")
        let document = try XCTUnwrap(controller.document as? TextDocument)
        XCTAssertTrue(document.isLargeFile)
        XCTAssertFalse(document.isTooLargeToEdit)
        let window = try XCTUnwrap(controller.window)
        XCTAssertEqual(window.title, document.displayName, "the title stays the plain document name")
        XCTAssertFalse(window.title.contains("Large file"))
        XCTAssertEqual(window.subtitle, DocumentWindowController.largeFileTitleNote)
    }

    func testReadOnlyNoteIsInTheSubtitleAndTheTitleIsTheName() throws {
        TextDocument.readOnlyThreshold = 10
        let controller = try window(String(repeating: "y", count: 14) + "\n")
        let document = try XCTUnwrap(controller.document as? TextDocument)
        XCTAssertTrue(document.isTooLargeToEdit)
        let window = try XCTUnwrap(controller.window)
        XCTAssertEqual(window.title, document.displayName)
        XCTAssertEqual(window.subtitle, DocumentWindowController.readOnlyTitleNote(byteCount: document.readByteCount))
    }

    func testAnOrdinaryFileHasNoSubtitle() throws {
        let controller = try window("small\n")
        let document = try XCTUnwrap(controller.document as? TextDocument)
        XCTAssertFalse(document.isLargeFile)
        XCTAssertEqual(controller.window?.subtitle, "")
        XCTAssertEqual(controller.window?.title, document.displayName)
    }

    // MARK: 2. A click on a background window does not scroll the text (U9)

    func testDocumentMapAcceptsNoFirstMouse() throws {
        let controller = try window(String(repeating: "line\n", count: 60))
        XCTAssertFalse(controller.documentMap.acceptsFirstMouse(for: nil))
    }

    // MARK: 3. The map is not a VoiceOver element (K10)

    func testDocumentMapIsNotAnAccessibilityElement() throws {
        let controller = try window(String(repeating: "line\n", count: 60))
        XCTAssertFalse(controller.documentMap.isAccessibilityElement())
    }

    // MARK: 4. Increase Contrast darkens the gutter's numbers (K11)

    /// The seam stands for the system setting: on this macOS the
    /// accessibility appearance names resolve to plain Aqua, so the
    /// appearance cannot say it.
    func testGutterNumbersAreStrongerUnderIncreaseContrast() throws {
        let color = LineNumberRulerView.numberColor
        let aqua = try XCTUnwrap(NSAppearance(named: .aqua))
        IncreaseContrast.override = false
        let plain = resolved(color, in: aqua)
        IncreaseContrast.override = true
        let contrast = resolved(color, in: aqua)
        XCTAssertGreaterThan(contrast.alpha, plain.alpha + 0.01, "Increase Contrast uses its own, stronger colour")
        XCTAssertEqual(contrast.alpha, 1, accuracy: 0.01, "full-strength label colour under Increase Contrast")
    }

    /// A dynamic colour can resolve off the main thread; reading the
    /// setting there must not trap (R2 "Uncertain" item, IncreaseContrast).
    func testIncreaseContrastIsReadableOffTheMainThread() throws {
        IncreaseContrast.override = nil
        let offMain = DispatchQueue.global().sync(execute: contrastSettingOffMain)
        let onMain = IncreaseContrast.isOn(in: try XCTUnwrap(NSAppearance(named: .aqua)))
        XCTAssertEqual(offMain, onMain, "the setting reads differently off the main thread")
    }

    // MARK: 5. Zoom lands at once under Reduce Motion (K12)

    func testZoomSetsTheMagnificationAtOnceUnderReduceMotion() throws {
        let controller = try window(String(repeating: "line\n", count: 60))
        ScalingScrollView.animatesZoom = true
        ScalingScrollView.reducesMotion = { true }
        let scrollView = controller.scrollView
        scrollView.magnification = 1
        scrollView.zoomIn(nil)
        XCTAssertEqual(scrollView.magnification, 2, accuracy: 0.001, "no animation to wait for")
    }

    // MARK: 6. A backing-scale change redraws the gutter (K13)

    func testBackingScaleChangeMarksTheGutterForDisplay() throws {
        // The gutter is hidden by default (1.2.1) and for a large file; this
        // document is neither, so the gutter shows and draws.
        TextDocument.largeFileThreshold = 1_000_000
        Defaults.store.set(true, forKey: Defaults.showLineNumbersKey)
        ViewOptionsCommand.updateWindows()
        let controller = try window(String(repeating: "line\n", count: 60))
        let ruler = controller.lineNumberView
        XCTAssertTrue(controller.scrollView.rulersVisible)
        ruler.needsDisplay = false
        ruler.viewDidChangeBackingProperties()
        XCTAssertTrue(ruler.needsDisplay, "the gutter redraws at the new scale")
    }
}

/// Reads the setting on the calling thread. A top-level function, so the
/// closure that runs it on a background queue does not inherit the test's main-actor isolation.
nonisolated private func contrastSettingOffMain() -> Bool {
    IncreaseContrast.isOn(in: NSAppearance(named: .aqua)!)
}
