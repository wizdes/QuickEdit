import AppKit
import XCTest
@testable import QuickEdit

/// The 1.3.0 audit's Settings fixes (docs/reviews/appstore-audit, U4 U6 U14
/// U15 U16 E2 X4 K8 K9 K20). Every test puts the app's real user defaults,
/// plain font and the shared restore confirmation back.
@MainActor
final class SettingsFixTests: XCTestCase {
    private var saved: SavedSettings!
    private var controllers: [SettingsWindowController] = []
    private var originalConfirm: SettingsWindowController.RestoreConfirmation!

    override func setUp() async throws {
        saved = SavedSettings()
        originalConfirm = SettingsWindowController.confirmRestore
    }

    override func tearDown() async throws {
        for controller in controllers { controller.window?.close() }
        controllers = []
        SettingsWindowController.confirmRestore = originalConfirm
        EncodingManager.shared.revertToDefault()
        saved.restore()
    }

    private func makeController() -> SettingsWindowController {
        let controller = SettingsWindowController()
        controller.loadSettingsWindowIfNeeded()
        controllers.append(controller)
        return controller
    }

    /// Every text field under `view`, its own and its subviews'.
    private func allTextFields(_ view: NSView) -> [NSTextField] {
        ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap(allTextFields)
    }

    /// Every button under `view`, its own and its subviews'.
    private func allButtons(_ view: NSView) -> [NSButton] {
        ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap(allButtons)
    }

    // MARK: Crash (U14)

    /// A negative stored encoding used to trap in UInt(raw) when the window
    /// was built, so every open of Settings crashed.
    func testNegativeEncodingDefaultOpensSettingsWithoutTrap() throws {
        Defaults.store.set(-1, forKey: DefaultsKey.plainTextEncoding.rawValue)
        Defaults.store.set(-7, forKey: DefaultsKey.plainTextEncodingForWrite.rawValue)
        let controller = makeController()
        XCTAssertNotNil(controller.window)
        XCTAssertNil(SettingsWindowController.encoding(for: .plainTextEncoding))
        XCTAssertNil(SettingsWindowController.encoding(for: .plainTextEncodingForWrite))
    }

    // MARK: Restore All Defaults asks first (U6)

    func testRestoreAllAsksFirstAndCancelChangesNothing() async throws {
        let controller = makeController()
        var shown: NSAlert?
        SettingsWindowController.confirmRestore = { alert, _ in
            shown = alert
            return .alertSecondButtonReturn
        }
        Defaults.store.set(4, forKey: DefaultsKey.tabWidth.rawValue)
        Defaults.store.set(true, forKey: DefaultsKey.numberPagesWhenPrinting.rawValue)

        await controller.confirmRestoreAllDefaults()

        let alert = try XCTUnwrap(shown)
        XCTAssertEqual(alert.messageText, "Restore all settings to their defaults?")
        XCTAssertEqual(alert.informativeText, "This also resets your keyboard shortcuts, font and window size.")
        XCTAssertEqual(alert.buttons.map(\.title), ["Restore", "Cancel"])
        XCTAssertEqual(Defaults.store.integer(forKey: DefaultsKey.tabWidth.rawValue), 4)
        XCTAssertTrue(Defaults.store.bool(forKey: DefaultsKey.numberPagesWhenPrinting.rawValue))
    }

    func testRestoreAllResetsWhenConfirmed() async throws {
        let controller = makeController()
        SettingsWindowController.confirmRestore = { _, _ in .alertFirstButtonReturn }
        Defaults.store.set(4, forKey: DefaultsKey.tabWidth.rawValue)
        Defaults.store.set(true, forKey: DefaultsKey.numberPagesWhenPrinting.rawValue)

        await controller.confirmRestoreAllDefaults()

        XCTAssertEqual(Defaults.store.integer(forKey: DefaultsKey.tabWidth.rawValue),
                       Defaults.registeredValues()[DefaultsKey.tabWidth.rawValue] as? Int)
        XCTAssertFalse(Defaults.store.bool(forKey: DefaultsKey.numberPagesWhenPrinting.rawValue))
        XCTAssertNil(saved.persisted?[DefaultsKey.tabWidth.rawValue])
    }

    // MARK: Wording (U15 E2 X4 K8 K9 K20)

    /// The New Document note said "Use the Format menu", which has no font
    /// items; the font and these settings only reach new windows.
    func testNewDocumentNoteSaysTheSettingsApplyToNewWindows() throws {
        let controller = makeController()
        let newDocument = try XCTUnwrap(controller.tabView?.tabViewItems[0].view)
        let texts = allTextFields(newDocument).map(\.stringValue)
        XCTAssertTrue(texts.contains("These settings apply to new windows."), texts.description)
        XCTAssertFalse(texts.contains { $0.contains("Format menu") })
    }

    func testRestoreTooltipSaysSettingsNotPreferences() throws {
        let controller = makeController()
        let restore = try XCTUnwrap(controller.restoreButton)
        XCTAssertEqual(restore.toolTip, "Restore all settings to their initial values.")
    }

    func testNoSettingsTextOrButtonUsesThreeDots() throws {
        let controller = makeController()
        let window = try XCTUnwrap(controller.window)
        let content = try XCTUnwrap(window.contentView)
        let titles = allButtons(content).map(\.title) + allTextFields(content).map(\.stringValue)
        XCTAssertFalse(titles.contains { $0.contains("...") }, titles.description)
        let change = try XCTUnwrap(controller.changeFontButton)
        XCTAssertEqual(change.title, "Change\u{2026}")
    }

    func testWhenSavingAFileHasNoColon() throws {
        let controller = makeController()
        let openAndSave = try XCTUnwrap(controller.tabView?.tabViewItems[1].view)
        let texts = allTextFields(openAndSave).map(\.stringValue)
        XCTAssertTrue(texts.contains("When Saving a File"), texts.description)
        XCTAssertFalse(texts.contains("When Saving a File:"))
    }

    func testCustomizeEncodingsButtonsAreTitleCaseAndSmall() throws {
        let panel = EncodingManager.shared.makePanel()
        let buttons = (panel.contentView?.subviews ?? []).compactMap { $0 as? NSButton }
        XCTAssertEqual(buttons.map(\.title), ["Select All", "Clear All", "Revert to Default"])
        for button in buttons {
            XCTAssertEqual(button.controlSize, .small, button.title)
            XCTAssertEqual(button.font?.pointSize, NSFont.systemFontSize(for: .small), button.title)
        }
        // The right edge stays where it was: the last button ends at x 335.
        let revert = try XCTUnwrap(buttons.last)
        XCTAssertEqual(revert.frame.maxX, 335, accuracy: 0.5)
    }

    /// A checkbox click used to reload the whole list, which dropped the
    /// keyboard and VoiceOver focus. The clicked row's control stays put.
    func testTogglingAnEncodingKeepsItsCheckboxInTheList() throws {
        let panel = EncodingManager.shared.makePanel()
        let table = try XCTUnwrap(panel.contentView?.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? NSTableView }.first)
        let row = try XCTUnwrap(EncodingManager.allAvailableEncodings.firstIndex(of: .utf8))
        table.scrollRowToVisible(row)
        panel.contentView?.layoutSubtreeIfNeeded()
        let box = try XCTUnwrap(table.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSButton)
        box.performClick(nil)
        XCTAssertFalse(EncodingManager.enabledEncodings().contains(.utf8))
        let after = try XCTUnwrap(table.view(atColumn: 0, row: row, makeIfNecessary: false) as? NSButton)
        XCTAssertTrue(after === box, "the row's checkbox was rebuilt")
        XCTAssertEqual(after.state, .off)
    }

    // MARK: Keyboard message (U4 K20-style VoiceOver value, layout)

    func testMessageAccessibilityValueFollowsTheShownText() throws {
        let menu = MainMenu.build()
        let tab = KeyboardTabController(menuBar: { menu })
        tab.startRecording("file.save")
        XCTAssertEqual(tab.messageField.accessibilityValue() as? String, KeyboardTabController.hintText)
        tab.handle(.candidate(KeyShortcut("o")))
        let refusal = try XCTUnwrap(tab.refusal?.message)
        let shown = tab.messageField.accessibilityValue() as? String ?? ""
        XCTAssertTrue(shown.hasSuffix(refusal), shown)
        tab.handle(.cancel)
        XCTAssertEqual(tab.messageField.stringValue, "")
        let value = tab.messageField.accessibilityValue() as? String
        XCTAssertTrue(value?.isEmpty ?? true, "the old refusal is still the VoiceOver value: \(value ?? "nil")")
    }

    func testMessageFieldIsThirtyPointsHigh() {
        let tab = KeyboardTabController(menuBar: { MainMenu.build() })
        XCTAssertEqual(tab.messageField.frame.height, 30)
    }

    // MARK: Reloads only for shortcut changes (K9)

    func testDefaultsChangeThatIsNotShortcutsDoesNotReloadTheTable() throws {
        let controller = makeController()
        let tab = try XCTUnwrap(controller.keyboardTab)
        let before = tab.reloadCount

        Defaults.store.set(7, forKey: DefaultsKey.tabWidth.rawValue)
        controller.refreshControls()
        XCTAssertEqual(tab.reloadCount, before, "a tab width change reloaded the shortcut table")

        let shortcut = KeyShortcut("y", [.command, .shift]).normalized.storedValue
        Defaults.store.set(["file.new": shortcut], forKey: Defaults.keyboardShortcutsKey)
        controller.refreshControls()
        XCTAssertGreaterThan(tab.reloadCount, before, "a shortcut change did not reload the table")
    }

    // MARK: Restore All pressed twice asks once (R2M11)

    /// The second press arrives while the first sheet is still up; it must
    /// not queue a second confirmation.
    func testRestoreAllPressedTwiceAsksOnce() async throws {
        let controller = makeController()
        var asked = 0
        SettingsWindowController.confirmRestore = { _, _ in
            asked += 1
            await Task.yield()
            return .alertSecondButtonReturn
        }
        let first = Task { await controller.confirmRestoreAllDefaults() }
        let second = Task { await controller.confirmRestoreAllDefaults() }
        await first.value
        await second.value
        XCTAssertEqual(asked, 1, "two presses showed \(asked) confirmations")
    }

    /// Restore Keyboard Defaults pressed twice asks once too (final review).
    func testRestoreKeyboardPressedTwiceAsksOnce() async throws {
        let controller = makeController()
        let tab = try XCTUnwrap(controller.keyboardTab)
        var asked = 0
        SettingsWindowController.confirmRestore = { _, _ in
            asked += 1
            await Task.yield()
            return .alertSecondButtonReturn
        }
        let first = Task { await tab.confirmRestoreKeyboardDefaults() }
        let second = Task { await tab.confirmRestoreKeyboardDefaults() }
        await first.value
        await second.value
        XCTAssertEqual(asked, 1, "two presses showed \(asked) confirmations")
    }

    // MARK: Restore Keyboard Defaults asks first (R2M11)

    /// Drives the button's action, which starts the confirmation as a task.
    private func pressRestoreKeyboardDefaults(_ tab: KeyboardTabController) async {
        tab.restoreKeyboardDefaults(nil)
        for _ in 0..<10 { await Task.yield() }
    }

    func testRestoreKeyboardDefaultsAsksAndCancelKeepsShortcuts() async throws {
        let menu = MainMenu.build()
        let found = try XCTUnwrap(Shortcuts.commandItems(in: menu).first { $0.command.id == "file.new" })
        Shortcuts.set(KeyShortcut("y", [.command, .shift]), for: found.command, applyingTo: menu)
        let tab = KeyboardTabController(menuBar: { menu })
        var shown: NSAlert?
        SettingsWindowController.confirmRestore = { alert, _ in
            shown = alert
            return .alertSecondButtonReturn
        }

        await pressRestoreKeyboardDefaults(tab)

        let alert = try XCTUnwrap(shown, "Restore Keyboard Defaults did not ask")
        XCTAssertEqual(alert.messageText, "Restore all keyboard shortcuts to their defaults?")
        XCTAssertEqual(alert.buttons.map(\.title), ["Restore", "Cancel"])
        XCTAssertNotNil(Shortcuts.overrides()["file.new"], "Cancel removed the custom shortcut")
    }

    func testRestoreKeyboardDefaultsResetsWhenConfirmed() async throws {
        let menu = MainMenu.build()
        let found = try XCTUnwrap(Shortcuts.commandItems(in: menu).first { $0.command.id == "file.new" })
        Shortcuts.set(KeyShortcut("y", [.command, .shift]), for: found.command, applyingTo: menu)
        let tab = KeyboardTabController(menuBar: { menu })
        var asked = 0
        SettingsWindowController.confirmRestore = { _, _ in
            asked += 1
            return .alertFirstButtonReturn
        }

        await pressRestoreKeyboardDefaults(tab)

        XCTAssertEqual(asked, 1)
        XCTAssertNil(Shortcuts.overrides()["file.new"], "Restore did not reset the shortcut")
    }

    // MARK: Writing Tools wording (R2A12)

    func testWritingToolsTooltipDoesNotNameApple() throws {
        let controller = makeController()
        let box = try XCTUnwrap(controller.viewCheckboxes[Defaults.showWritingToolsKey])
        let tip = try XCTUnwrap(box.toolTip)
        XCTAssertFalse(tip.contains("Apple"), "the tooltip names Apple: \(tip)")
        XCTAssertTrue(tip.hasPrefix("Select to show Writing Tools"), tip)
    }
}
