import AppKit
import XCTest
@testable import QuickEdit

/// 1.2.3 user request: a window resized by hand sets the size of new
/// windows. The text area, in characters and lines of the new-document
/// font at actual size, is saved to WidthInChars and HeightInChars when a
/// live resize ends.
@MainActor
final class WindowSizeMemoryTests: XCTestCase {
    private var saved: SavedSettings!
    private var documents: [NSDocument] = []

    override func setUp() async throws {
        saved = SavedSettings()
        ScalingScrollView.animatesZoom = false
    }

    override func tearDown() async throws {
        for document in documents {
            document.updateChangeCount(.changeCleared)
            document.close()
        }
        documents = []
        ScalingScrollView.animatesZoom = true
        saved.restore()
    }

    private func window(_ text: String = "x") throws -> DocumentWindowController {
        let document = TextDocument()
        document.textStorage.replaceCharacters(in: NSRange(location: 0, length: 0),
                                               with: NSAttributedString(string: text, attributes: TextViewFactory.plainTextAttributes()))
        document.makeWindowControllers()
        documents.append(document)
        let controller = try XCTUnwrap(document.windowControllers.first as? DocumentWindowController)
        controller.window?.orderFront(nil)
        settle(controller)
        return controller
    }

    private func settle(_ controller: DocumentWindowController) {
        controller.window?.layoutIfNeeded()
        controller.window?.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }

    private var font: NSFont { TextViewFactory.plainFont() }

    /// Resizes the window so the text area is `columns` x `rows`, then
    /// ends a live resize as a hand resize would.
    private func resizeByHand(_ controller: DocumentWindowController, columns: Int, rows: Int) {
        let width = CGFloat(columns) * TextViewFactory.xAdvance(of: font)
        controller.resizeWindow(forViewSize: NSSize(width: width,
                                                    height: CGFloat(rows) * TextViewFactory.lineHeight(of: font)))
        settle(controller)
        controller.windowDidEndLiveResize(Notification(name: NSWindow.didEndLiveResizeNotification,
                                                       object: controller.window))
    }

    private func savedSize() -> (Int, Int) {
        (Defaults.integer(.widthInChars), Defaults.integer(.heightInChars))
    }

    func testFreshWindowReadsBackTheDefaultSize() throws {
        let controller = try window()
        let size = try XCTUnwrap(controller.textSizeInCharacters())
        XCTAssertEqual(size.columns, 90)
        XCTAssertEqual(size.rows, 30)
        controller.windowDidEndLiveResize(Notification(name: NSWindow.didEndLiveResizeNotification))
        XCTAssertNil(saved.persisted?[DefaultsKey.widthInChars.rawValue], "an unchanged size writes nothing")
        XCTAssertNil(saved.persisted?[DefaultsKey.heightInChars.rawValue])
    }

    func testHandResizeSavesColumnsAndRows() throws {
        let controller = try window()
        resizeByHand(controller, columns: 72, rows: 20)
        XCTAssertTrue(savedSize() == (72, 20), "saved \(savedSize())")
        XCTAssertEqual(saved.persisted?[DefaultsKey.widthInChars.rawValue] as? Int, 72)
        XCTAssertEqual(saved.persisted?[DefaultsKey.heightInChars.rawValue] as? Int, 20)
    }

    /// A saved size below the minimum (1.2.x, or typed in Settings) opens at
    /// the minimum, never as a sliver (final review).
    func testSavedSizeBelowTheMinimumOpensAtTheMinimum() throws {
        Defaults.store.set(5, forKey: DefaultsKey.widthInChars.rawValue)
        Defaults.store.set(1, forKey: DefaultsKey.heightInChars.rawValue)
        let size = TextViewFactory.initialContentSize()
        XCTAssertGreaterThanOrEqual(size.width, CGFloat(DocumentWindowController.minimumColumns) * TextViewFactory.xAdvance(of: font))
        XCTAssertGreaterThanOrEqual(size.height, CGFloat(DocumentWindowController.minimumRows) * TextViewFactory.lineHeight(of: font) - 0.5)
    }

    func testNewWindowOpensAtTheSavedSize() throws {
        let first = try window()
        resizeByHand(first, columns: 110, rows: 44)
        let second = try window()
        let size = try XCTUnwrap(second.textSizeInCharacters())
        XCTAssertEqual(size.columns, 110)
        XCTAssertEqual(size.rows, 44)
        XCTAssertEqual(second.window?.frame.size.width ?? 0, first.window?.frame.size.width ?? -1, accuracy: 0.5)
        XCTAssertEqual(second.window?.frame.size.height ?? 0, first.window?.frame.size.height ?? -1, accuracy: 0.5)
    }

    func testFrameChangeWithoutLiveResizeDoesNotSave() throws {
        let controller = try window()
        controller.resizeWindow(forViewSize: NSSize(width: 40 * TextViewFactory.xAdvance(of: font),
                                                    height: 10 * TextViewFactory.lineHeight(of: font)))
        settle(controller)
        XCTAssertTrue(savedSize() == (90, 30), "saved \(savedSize())")
    }

    func testWrapToPageDoesNotSave() throws {
        let controller = try window()
        try XCTUnwrap(controller.document as? TextDocument).hasMultiplePages = true
        settle(controller)
        XCTAssertTrue(controller.hasMultiplePages)
        XCTAssertNil(controller.textSizeInCharacters())
        controller.window?.setFrame(NSRect(x: 100, y: 100, width: 500, height: 400), display: true)
        settle(controller)
        controller.windowDidEndLiveResize(Notification(name: NSWindow.didEndLiveResizeNotification))
        XCTAssertTrue(savedSize() == (90, 30), "saved \(savedSize())")
    }

    func testGutterIsNotCountedAsColumns() throws {
        Defaults.store.set(true, forKey: Defaults.showLineNumbersKey)
        Defaults.store.set(true, forKey: Defaults.showDocumentMapKey)
        let controller = try window((1...500).map { "line \($0)" }.joined(separator: "\n"))
        XCTAssertGreaterThan(controller.gutterWidth, 10, "the gutter shows")
        XCTAssertGreaterThan(controller.sideWidth, controller.gutterWidth, "the map shows")
        resizeByHand(controller, columns: 64, rows: 25)
        XCTAssertTrue(savedSize() == (64, 25), "saved \(savedSize())")
    }

    func testZoomedTextSavesActualSizeCharacters() throws {
        let controller = try window()
        controller.scrollView.zoomIn(nil)
        settle(controller)
        XCTAssertEqual(controller.scrollView.magnification, 2, accuracy: 0.01)
        // 120 x 40 characters on screen at 200% are 120 x 40 at actual size:
        // the window area is in points, which zoom does not change.
        resizeByHand(controller, columns: 120, rows: 40)
        XCTAssertTrue(savedSize() == (120, 40), "saved \(savedSize())")
    }

    func testMinimumContentSizeFitsTwentyByFiveCharacters() throws {
        let controller = try window()
        let minimum = try XCTUnwrap(controller.window?.contentMinSize)
        let width = CGFloat(DocumentWindowController.minimumColumns) * TextViewFactory.xAdvance(of: font)
        let height = CGFloat(DocumentWindowController.minimumRows) * TextViewFactory.lineHeight(of: font)
        XCTAssertEqual(DocumentWindowController.minimumColumns, 20)
        XCTAssertEqual(DocumentWindowController.minimumRows, 5)
        XCTAssertGreaterThanOrEqual(minimum.width, width, "min width \(minimum.width) for \(width)")
        XCTAssertGreaterThanOrEqual(minimum.height, height, "min height \(minimum.height) for \(height)")
    }

    func testZoomedOutSavesPhysicalSizeInCharacters() throws {
        let controller = try window()
        controller.scrollView.magnification = 0.25
        settle(controller)
        XCTAssertEqual(controller.scrollView.magnification, 0.25, accuracy: 0.01)
        // 72 x 20 characters of the window at 25% are 72 x 20 at actual size, not 4x.
        resizeByHand(controller, columns: 72, rows: 20)
        XCTAssertTrue(savedSize() == (72, 20), "saved \(savedSize())")
    }

    func testTinyFrameSavesNoLessThanTwentyByFive() throws {
        let controller = try window()
        let origin = controller.window?.frame.origin ?? .zero
        controller.window?.setFrame(NSRect(origin: origin, size: NSSize(width: 40, height: 40)), display: true)
        settle(controller)
        controller.windowDidEndLiveResize(Notification(name: NSWindow.didEndLiveResizeNotification,
                                                       object: controller.window))
        let (columns, rows) = savedSize()
        XCTAssertGreaterThanOrEqual(columns, DocumentWindowController.minimumColumns, "saved \(savedSize())")
        XCTAssertGreaterThanOrEqual(rows, DocumentWindowController.minimumRows, "saved \(savedSize())")
    }

    func testHugeWidthOpensInsideTheScreen() throws {
        Defaults.store.set(10_000, forKey: DefaultsKey.widthInChars.rawValue)
        let controller = try window()
        let visible = try XCTUnwrap(NSScreen.main?.visibleFrame)
        let frame = try XCTUnwrap(controller.window?.frame)
        XCTAssertLessThanOrEqual(frame.width, visible.width, "window \(frame) on screen \(visible)")
        XCTAssertLessThanOrEqual(frame.height, visible.height, "window \(frame) on screen \(visible)")
        let text = controller.scrollView.frame
        XCTAssertLessThanOrEqual(text.width, visible.width, "text area \(text) on screen \(visible)")
        XCTAssertLessThanOrEqual(controller.window?.contentView?.frame.width ?? 0, visible.width, "content view on screen \(visible)")
    }

    // MARK: Minimum size follows the gutter and the font (R2M7)

    func testMinimumWidthGrowsWithTheGutterAndShrinksBack() throws {
        Defaults.store.set(false, forKey: Defaults.showLineNumbersKey)
        let controller = try window()
        controller.updateGutterAndMap()
        let win = try XCTUnwrap(controller.window)
        let off = win.contentMinSize.width

        Defaults.store.set(true, forKey: Defaults.showLineNumbersKey)
        controller.updateGutterAndMap()
        settle(controller)
        let on = win.contentMinSize.width
        XCTAssertGreaterThan(on, off, "the gutter is not in the minimum width (off \(off), on \(on))")

        Defaults.store.set(false, forKey: Defaults.showLineNumbersKey)
        controller.updateGutterAndMap()
        XCTAssertEqual(win.contentMinSize.width, off, "the minimum width kept the gutter after it was hidden")
    }

    func testMinimumSizeNeverBiggerThanTheScreenWithAHugeFont() throws {
        let controller = try window()
        let screen = try XCTUnwrap(controller.window?.screen ?? NSScreen.main)
        // 144 pt, and 288 pt: on a wide screen 144 pt alone fits, so the
        // bigger size is the one that can exceed it.
        for points: CGFloat in [144, 288] {
            controller.refreshMinimumContentSize(font: NSFont.monospacedSystemFont(ofSize: points, weight: .regular))
            let minimum = try XCTUnwrap(controller.window).contentMinSize
            XCTAssertLessThanOrEqual(minimum.width, screen.visibleFrame.width, "\(points) pt: width on screen \(screen.visibleFrame)")
            XCTAssertLessThanOrEqual(minimum.height, screen.visibleFrame.height, "\(points) pt: height on screen \(screen.visibleFrame)")
        }
    }
}
