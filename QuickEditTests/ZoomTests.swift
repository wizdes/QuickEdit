import AppKit
import XCTest
@testable import QuickEdit

/// M5 n1: View > Actual Size, Zoom In and Zoom Out on ScalingScrollView
/// (reference/apple/ScalingScrollView.m, docs/codemap.md 5.4).
@MainActor
final class ZoomTests: XCTestCase {
    private var windows: [NSWindow] = []
    /// A text view does not keep its storage alive; this does.
    private var storages: [NSTextStorage] = []
    private var saved: SavedSettings!

    override func setUp() async throws {
        ScalingScrollView.animatesZoom = false
        saved = SavedSettings()
    }

    override func tearDown() async throws {
        saved.restore()
        ScalingScrollView.animatesZoom = true
        for window in windows { window.close() }
        windows = []
        storages = []
    }

    /// A scroll view around a text view, in an offscreen window.
    private func makeScrollView() -> (ScalingScrollView, NSTextView) {
        let size = NSSize(width: 400, height: 300)
        let scrollView = ScalingScrollView(frame: NSRect(origin: .zero, size: size))
        let storage = NSTextStorage(string: "zoom me", attributes: TextViewFactory.plainTextAttributes())
        let textView = TextViewFactory.makeTextView(storage: storage, size: size)
        scrollView.documentView = textView
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = scrollView
        window.makeFirstResponder(textView)
        windows.append(window)
        storages.append(storage)
        return (scrollView, textView)
    }

    private func viewMenu() throws -> NSMenu {
        try XCTUnwrap(MainMenu.build().item(withTitle: "View")?.submenu, "no View menu")
    }

    private func item(_ title: String) throws -> NSMenuItem {
        try XCTUnwrap(viewMenu().item(withTitle: title), "no View > \(title)")
    }

    /// Sends the item's action up the responder chain from the text view,
    /// the way the menu does from the key window's first responder.
    private func choose(_ item: NSMenuItem, from textView: NSTextView, file: StaticString = #filePath, line: UInt = #line) {
        guard let action = item.action else { return XCTFail("\(item.title) has no action", file: file, line: line) }
        XCTAssertTrue(textView.tryToPerform(action, with: item), "\(item.title) was not handled", file: file, line: line)
    }

    private func isEnabled(_ item: NSMenuItem, in scrollView: ScalingScrollView) -> Bool {
        scrollView.validateMenuItem(item)
    }

    func testViewMenuItems() throws {
        let menu = try viewMenu()
        // 1.2.0 added Show Line Numbers and Show Document Map.
        // m2 menu cleanup: a hidden "Zoom In" with the + key sits after Zoom In.
        XCTAssertEqual(menu.items.map(\.title), ["Actual Size", "Zoom In", "Zoom In", "Zoom Out", "",
                                                 "Show Line Numbers", "Show Document Map", "", "Enter Full Screen"])
        XCTAssertTrue(menu.items[4].isSeparatorItem)
        XCTAssertTrue(menu.items[7].isSeparatorItem)
        let fullScreen = menu.items[8]
        XCTAssertEqual(fullScreen.action, #selector(NSWindow.toggleFullScreen(_:)))
        XCTAssertEqual(fullScreen.keyEquivalent, "f")
        XCTAssertEqual(fullScreen.keyEquivalentModifierMask, [.command, .control])
        let actual = try item("Actual Size"), zoomIn = try item("Zoom In"), zoomOut = try item("Zoom Out")
        XCTAssertEqual(actual.action, #selector(ScalingScrollView.zoomToActualSize(_:)))
        // 1.2.2 (user request): Cmd+. resets, Cmd+= zooms in, Cmd+- zooms out.
        // Cmd+0 is Last Tab now.
        XCTAssertEqual(actual.keyEquivalent, ".")
        XCTAssertEqual(actual.keyEquivalentModifierMask, [.command])
        XCTAssertEqual(zoomIn.action, #selector(ScalingScrollView.zoomIn(_:)))
        XCTAssertEqual(zoomIn.keyEquivalent, "=")
        XCTAssertEqual(zoomIn.keyEquivalentModifierMask, [.command])
        XCTAssertEqual(zoomOut.action, #selector(ScalingScrollView.zoomOut(_:)))
        XCTAssertEqual(zoomOut.keyEquivalent, "-")
        XCTAssertEqual(zoomOut.keyEquivalentModifierMask, [.command])
        XCTAssertEqual(MainMenu.build().items.map(\.title),
                       ["QuickEdit", "File", "Edit", "Format", "View", "Window", "Help"])
    }

    func testScrollViewLimits() {
        let (scrollView, _) = makeScrollView()
        XCTAssertTrue(scrollView.allowsMagnification)
        XCTAssertEqual(scrollView.minMagnification, 0.25)
        XCTAssertEqual(scrollView.maxMagnification, 16.0)
        XCTAssertEqual(scrollView.magnification, 1.0)
    }

    /// 100 -> 200 -> 400 -> 800 -> 1600 (Zoom In off), then down to 25 (Zoom Out off).
    func testMenuStepsUpToTheLimitAndBackDown() throws {
        let (scrollView, textView) = makeScrollView()
        let zoomIn = try item("Zoom In"), zoomOut = try item("Zoom Out")
        var seen: [CGFloat] = [scrollView.magnification]
        while isEnabled(zoomIn, in: scrollView) && seen.count < 10 {
            choose(zoomIn, from: textView)
            seen.append(scrollView.magnification)
        }
        XCTAssertEqual(seen, [1, 2, 4, 8, 16])
        XCTAssertFalse(isEnabled(zoomIn, in: scrollView), "Zoom In stays on at 1600%")
        XCTAssertTrue(isEnabled(zoomOut, in: scrollView))

        seen = [scrollView.magnification]
        while isEnabled(zoomOut, in: scrollView) && seen.count < 10 {
            choose(zoomOut, from: textView)
            seen.append(scrollView.magnification)
        }
        // 2 -> 1 is the snap rule, which here gives the plain halving.
        XCTAssertEqual(seen, [16, 8, 4, 2, 1, 0.5, 0.25])
        XCTAssertFalse(isEnabled(zoomOut, in: scrollView), "Zoom Out stays on at 25%")
        XCTAssertTrue(isEnabled(zoomIn, in: scrollView))

        choose(zoomIn, from: textView)
        choose(zoomIn, from: textView)
        choose(try item("Actual Size"), from: textView)
        XCTAssertEqual(scrollView.magnification, 1.0)
    }

    /// Zoom In from 40%-60% (open) lands on 100%; Zoom Out from 180%-220% too.
    func testSnapRules() {
        XCTAssertEqual(ScalingScrollView.zoomInScale(from: 0.45), 1.0)
        XCTAssertEqual(ScalingScrollView.zoomInScale(from: 0.5), 1.0)
        XCTAssertEqual(ScalingScrollView.zoomInScale(from: 0.59), 1.0)
        XCTAssertEqual(ScalingScrollView.zoomInScale(from: 0.4), 0.8, accuracy: 1e-9)
        XCTAssertEqual(ScalingScrollView.zoomInScale(from: 0.6), 1.2, accuracy: 1e-9)
        XCTAssertEqual(ScalingScrollView.zoomInScale(from: 0.25), 0.5)
        XCTAssertEqual(ScalingScrollView.zoomInScale(from: 10), 16, "never past 1600%")

        XCTAssertEqual(ScalingScrollView.zoomOutScale(from: 1.9), 1.0)
        XCTAssertEqual(ScalingScrollView.zoomOutScale(from: 2.0), 1.0)
        XCTAssertEqual(ScalingScrollView.zoomOutScale(from: 2.19), 1.0)
        XCTAssertEqual(ScalingScrollView.zoomOutScale(from: 1.8), 0.9, accuracy: 1e-9)
        XCTAssertEqual(ScalingScrollView.zoomOutScale(from: 2.2), 1.1, accuracy: 1e-9)
        XCTAssertEqual(ScalingScrollView.zoomOutScale(from: 0.3), 0.25, "never under 25%")
    }

    /// A pinch can leave any value; the menu steps from there.
    func testMenuStepsFromAPinchedValue() throws {
        let (scrollView, textView) = makeScrollView()
        scrollView.magnification = 0.55
        choose(try item("Zoom In"), from: textView)
        XCTAssertEqual(scrollView.magnification, 1.0)
        scrollView.magnification = 3.0
        choose(try item("Zoom Out"), from: textView)
        XCTAssertEqual(scrollView.magnification, 1.5, accuracy: 1e-9)
    }

    /// Document windows use the scaling scroll view.
    func testDocumentWindowScrollsWithScalingScrollView() throws {
        let document = TextDocument()
        document.makeWindowControllers()
        defer { document.close() }
        let controller = try XCTUnwrap(document.windowControllers.first as? DocumentWindowController)
        // Since 1.2.0 the scroll view sits in a container beside the map.
        XCTAssertTrue(controller.scrollView.superview === controller.window?.contentView)
        choose(try item("Zoom In"), from: controller.textView)
        XCTAssertEqual(controller.scrollView.magnification, 2.0)
    }

    /// Cmd++ (Cmd+= with Shift on US, the + key on German and other ISO
    /// keyboards) zooms in through a hidden second Zoom In. It has no
    /// command id, so Settings > Keyboard does not list it.
    func testZoomInHasAHiddenPlusKeyItem() throws {
        let plus = try XCTUnwrap(try viewMenu().items.first { $0.keyEquivalent == "+" }, "no Zoom In with the + key")
        XCTAssertEqual(plus.title, "Zoom In")
        XCTAssertEqual(plus.action, #selector(ScalingScrollView.zoomIn(_:)))
        XCTAssertEqual(plus.keyEquivalentModifierMask, [.command])
        XCTAssertTrue(plus.isHidden)
        XCTAssertTrue(plus.allowsKeyEquivalentWhenHidden)
        XCTAssertNil(plus.representedObject, "the + item must not be a Keyboard-list command")
        XCTAssertFalse(Shortcuts.commandItems(in: MainMenu.build()).contains { $0.item === plus })
    }

    /// The hidden + item follows Zoom In: it has no key while Zoom In has its
    /// own, and it yields to a Cmd++ that another command records (R2M4).
    func testHiddenPlusItemFollowsZoomInAndYieldsToCmdPlus() throws {
        let menu = MainMenu.build()
        let view = try XCTUnwrap(menu.item(withTitle: "View")?.submenu, "no View menu")
        let plus = try XCTUnwrap(view.items.first { $0.isHidden && $0.action == #selector(ScalingScrollView.zoomIn(_:)) })
        let zoomIn = try XCTUnwrap(Shortcuts.commandItems(in: menu).first { $0.command.id == "view.zoomIn" })
        XCTAssertEqual(plus.keyEquivalent, "+")

        Shortcuts.set(KeyShortcut("z", [.command, .shift]), for: zoomIn.command, applyingTo: menu)
        XCTAssertEqual(KeyShortcut(of: zoomIn.item), KeyShortcut("z", [.command, .shift]))
        XCTAssertEqual(plus.keyEquivalent, "", "the hidden + item has no key while Zoom In has its own")
        Shortcuts.set(nil, for: zoomIn.command, applyingTo: menu)
        XCTAssertEqual(plus.keyEquivalent, "+")
        // A cleared Zoom In (no key at all) clears the hidden Cmd++ too (final review).
        Shortcuts.set(KeyShortcut.empty, for: zoomIn.command, applyingTo: menu)
        XCTAssertEqual(plus.keyEquivalent, "", "a cleared Zoom In leaves no hidden Cmd++")
        Shortcuts.set(nil, for: zoomIn.command, applyingTo: menu)
        XCTAssertEqual(plus.keyEquivalent, "+")

        let minimize = try XCTUnwrap(Shortcuts.commandItems(in: menu).first { $0.command.id == "window.minimize" })
        let plusPress = KeyShortcut("+", [.command])
        XCTAssertNil(Shortcuts.refusal(for: plusPress, command: minimize.command, in: menu),
                     "Cmd++ is not refused because of the hidden item")
        Shortcuts.set(plusPress, for: minimize.command, applyingTo: menu)
        XCTAssertEqual(KeyShortcut(of: minimize.item), plusPress)
        XCTAssertEqual(plus.keyEquivalent, "", "the hidden item yields to Minimize's Cmd++")
        Shortcuts.set(nil, for: minimize.command, applyingTo: menu)
        XCTAssertEqual(plus.keyEquivalent, "+")
    }

    /// Cmd+. (Actual Size) acts only when a document window's text view has
    /// focus. A panel, the find bar or no window leaves it off, so Cmd+.
    /// still cancels there.
    func testActualSizeIsOnlyOnADocumentTextView() throws {
        let document = TextDocument()
        document.makeWindowControllers()
        defer { document.close() }
        let controller = try XCTUnwrap(document.windowControllers.first as? DocumentWindowController)
        let window = try XCTUnwrap(controller.window)
        let actual = try item("Actual Size")
        let command = ActualSizeCommand.shared
        let savedKeyWindow = command.keyWindow
        defer { command.keyWindow = savedKeyWindow }
        XCTAssertTrue(actual.target === command, "Actual Size goes through the one validator")

        command.keyWindow = { window }
        window.makeFirstResponder(controller.textView)
        XCTAssertTrue(command.validateMenuItem(actual), "the text view has focus")
        controller.scrollView.magnification = 2
        NSApp.sendAction(try XCTUnwrap(actual.action), to: actual.target, from: actual)
        XCTAssertEqual(controller.scrollView.magnification, 1.0, "Cmd+. resets the zoom")

        // The find bar (a text field's field editor) has focus.
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 120, height: 22))
        window.contentView?.addSubview(field)
        window.makeFirstResponder(field)
        XCTAssertFalse(command.validateMenuItem(actual), "the find field has focus")
        controller.scrollView.magnification = 2
        NSApp.sendAction(try XCTUnwrap(actual.action), to: actual.target, from: actual)
        XCTAssertEqual(controller.scrollView.magnification, 2.0, "Cmd+. does nothing in the find field")

        // A panel in front (Select Line, Settings) is not a document window.
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled],
                            backing: .buffered, defer: false)
        command.keyWindow = { panel }
        XCTAssertFalse(command.validateMenuItem(actual), "a panel is in front")
        command.keyWindow = { nil }
        XCTAssertFalse(command.validateMenuItem(actual), "no window is in front")
    }
}
