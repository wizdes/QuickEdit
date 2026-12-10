import AppKit
import XCTest
@testable import QuickEdit

/// M9 n3 (user decision U2): custom keyboard shortcuts. The store keeps
/// changes only, a change reaches the menu at once and after a relaunch
/// (a new MainMenu.build()), and a clash, a key macOS keeps, or a key with
/// no Cmd or Ctrl is refused with a message. Every test uses its own
/// defaults suite (SavedSettings) and its own built menu bar, never the
/// app's live one.
@MainActor
final class ShortcutTests: XCTestCase {
    private var saved: SavedSettings!
    private var controllers: [SettingsWindowController] = []

    override func setUp() async throws {
        saved = SavedSettings()
        // Every key press is read through a fake US layout, so no test depends
        // on the keyboard layout of the machine running it.
        KeyLayout.current = .usFake
    }

    override func tearDown() async throws {
        for controller in controllers { controller.window?.close() }
        controllers = []
        saved.restore()
        KeyLayout.current = .system
    }

    private func command(_ id: String, in menu: NSMenu) throws -> (NSMenuItem, MenuCommand) {
        let found = Shortcuts.commandItems(in: menu).first { $0.command.id == id }
        let pair = try XCTUnwrap(found, "no command \(id)")
        return (pair.item, pair.command)
    }

    // MARK: 1. Stable ids, defaults in code

    /// Every id, in menu order. Saved shortcuts are keyed by these, so an
    /// id must never change (a rename loses the user's shortcut).
    static let allIDs = [
        "app.about", "app.settings", "app.hide", "app.hideOthers", "app.showAll", "app.quit",
        "file.new", "file.newTab", "file.open", "file.close", "file.save", "file.duplicate", "file.saveAs",
        "file.rename", "file.moveTo", "file.saveAll", "file.revert", "file.exportPDF",
        "edit.undo", "edit.redo", "edit.cut", "edit.copy", "edit.paste", "edit.delete", "edit.complete",
        "edit.selectAll",
        "find.find", "find.replace", "find.next", "find.previous", "find.useSelection", "find.jump",
        "find.selectLine",
        "spelling.show", "spelling.checkNow", "spelling.whileTyping", "spelling.grammar", "spelling.correct",
        "substitutions.show", "substitutions.smartCopyPaste", "substitutions.smartQuotes",
        "substitutions.smartDashes", "substitutions.dataDetectors", "substitutions.textReplacement",
        "transformations.upper", "transformations.lower", "transformations.capitalize",
        "speech.start", "speech.stop",
        "format.preventEditing", "format.wrapToPage",
        "view.actualSize", "view.zoomIn", "view.zoomOut", "view.lineNumbers", "view.documentMap", "view.fullScreen",
        "window.minimize", "window.zoom", "window.previousTab", "window.nextTab",
        "window.tab1", "window.tab2", "window.tab3", "window.tab4", "window.tab5", "window.tab6", "window.tab7",
        "window.tab8", "window.tab9", "window.lastTab", "window.bringAllToFront",
    ]

    func testEveryCommandHasAStableUniqueID() {
        let ids = Shortcuts.commandItems(in: MainMenu.build()).map(\.command.id)
        XCTAssertEqual(ids, Self.allIDs)
        XCTAssertEqual(Set(ids).count, 72) // 61 before 1.2.0, plus 2 View and 9 Window items, plus Tab 9 in 1.2.2, minus Print in 1.3.0
    }

    func testDefaultShortcutsAreTheMenusOwnKeys() {
        for (item, command) in Shortcuts.commandItems(in: MainMenu.build()) {
            XCTAssertEqual(KeyShortcut(of: item), command.defaultShortcut, command.id)
        }
        XCTAssertNil(saved.store.object(forKey: Defaults.keyboardShortcutsKey), "nothing is saved by default")
    }

    /// Every command QuickEdit builds is in the app's live menu bar too:
    /// AppKit's own additions (Revert To, Share, Writing Tools) replace
    /// none. AppKit keeps a second Enter Full Screen item; it shares the
    /// command, so it gets the same shortcut.
    func testLiveMenuBarHasEveryCommand() throws {
        let live = try XCTUnwrap(NSApp.mainMenu)
        var ids: [String] = []
        for id in Shortcuts.commandItems(in: live).map(\.command.id) where ids.last != id { ids.append(id) }
        XCTAssertEqual(ids, Self.allIDs)
        let rows = Shortcuts.rows(for: live).filter { if case .command = $0 { true } else { false } }
        XCTAssertEqual(rows.count, 72, "one row per command in the live menu bar")
    }

    // MARK: 2. The store keeps changes only

    func testStoreKeepsOnlyChanges() throws {
        let menu = MainMenu.build()
        let (_, new) = try command("file.new", in: menu)
        let (_, save) = try command("file.save", in: menu)
        Shortcuts.set(KeyShortcut("y", [.command, .shift]), for: new, applyingTo: menu)
        Shortcuts.set(.empty, for: save, applyingTo: menu)
        let stored = try XCTUnwrap(saved.persisted?[Defaults.keyboardShortcutsKey] as? [String: [String: Any]])
        XCTAssertEqual(Set(stored.keys), ["file.new", "file.save"])
        XCTAssertEqual(stored["file.new"]?["key"] as? String, "y")
        XCTAssertEqual(stored["file.new"]?["modifiers"] as? Int,
                       Int(NSEvent.ModifierFlags([.command, .shift]).rawValue))
        XCTAssertEqual(stored["file.save"]?["key"] as? String, "")

        // Setting the default again removes the change; no changes, no key.
        Shortcuts.set(KeyShortcut("n"), for: new, applyingTo: menu)
        Shortcuts.set(nil, for: save, applyingTo: menu)
        XCTAssertNil(saved.persisted?[Defaults.keyboardShortcutsKey])
    }

    func testMalformedSavedEntryKeepsTheDefault() throws {
        saved.store.set(["file.new": ["key": 5], "file.open": ["key": "k", "modifiers": Int(NSEvent.ModifierFlags.command.rawValue)]],
                        forKey: Defaults.keyboardShortcutsKey)
        let menu = MainMenu.build()
        XCTAssertEqual(KeyShortcut(of: try command("file.new", in: menu).0), KeyShortcut("n"))
        XCTAssertEqual(KeyShortcut(of: try command("file.open", in: menu).0), KeyShortcut("k"))
    }

    // MARK: 3. Applied at once, and after a relaunch

    func testChangeAppliesToTheMenuAtOnceAndAfterARelaunch() throws {
        let menu = MainMenu.build()
        let (item, new) = try command("file.new", in: menu)
        Shortcuts.set(KeyShortcut("y", [.command, .shift]), for: new, applyingTo: menu)
        XCTAssertEqual(item.keyEquivalent, "y")
        XCTAssertEqual(item.keyEquivalentModifierMask, [.command, .shift])
        // A relaunch builds the menu bar again from the saved changes.
        let relaunched = MainMenu.build()
        let (again, _) = try command("file.new", in: relaunched)
        XCTAssertEqual(again.keyEquivalent, "y")
        XCTAssertEqual(again.keyEquivalentModifierMask, [.command, .shift])
        // The menu really answers the new key, and no longer the old one.
        XCTAssertTrue(try menuAnswers(relaunched, "y", [.command, .shift]) === again)
        XCTAssertNil(try menuAnswers(relaunched, "n", [.command]))
    }

    /// The item `menu` runs for this key press: the event goes through
    /// AppKit's own `NSMenu.performKeyEquivalent` (M9 review row 6). Every
    /// command item's action is pointed at a spy first, so nothing really
    /// runs, and the spy names the item AppKit chose.
    private func menuAnswers(_ menu: NSMenu, _ key: String, _ modifiers: NSEvent.ModifierFlags) throws -> NSMenuItem? {
        let keyCodes: [String: UInt16] = ["y": 16, "n": 45, "p": 35, "s": 1, "o": 31]
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                                   timestamp: 0, windowNumber: 0, context: nil,
                                                   characters: modifiers.contains(.shift) ? key.uppercased() : key,
                                                   charactersIgnoringModifiers: key,
                                                   isARepeat: false, keyCode: try XCTUnwrap(keyCodes[key], key)))
        let spy = MenuActionSpy()
        for (item, _) in Shortcuts.commandItems(in: menu) {
            item.target = spy
            item.action = #selector(MenuActionSpy.ran(_:))
        }
        let handled = menu.performKeyEquivalent(with: event)
        XCTAssertEqual(handled, spy.ran != nil, "performKeyEquivalent said \(handled), the spy saw \(String(describing: spy.ran))")
        return spy.ran
    }

    /// Two commands, one key, never: resetting New to Cmd+N while Print
    /// has Cmd+N is refused with the recorder's clash message (M9 review
    /// row 1), by the reset button and by Delete on the row.
    func testResettingARowWhoseDefaultKeyIsTakenIsRefused() throws {
        let menu = MainMenu.build()
        let tab = makeTab(menu)
        let (newItem, new) = try command("file.new", in: menu)
        let (printItem, print) = try command("file.exportPDF", in: menu)
        let moved = KeyShortcut("n", [.control, .option, .command])
        Shortcuts.set(moved, for: new, applyingTo: menu)
        Shortcuts.set(KeyShortcut("n"), for: print, applyingTo: menu)
        tab.reload()
        let expected = "\u{2318}N is already used by \u{201C}Export as PDF\u{2026}\u{201D} in the File menu."
        XCTAssertEqual(Shortcuts.resetRefusal(for: new, in: menu)?.message, expected)

        let row = try XCTUnwrap(tab.row(of: "file.new"))
        let reset = tab.tableView.view(atColumn: 1, row: row, makeIfNecessary: true)?.subviews
            .first { $0.identifier == KeyboardTabController.resetButtonIdentifier("file.new") } as? NSButton
        try XCTUnwrap(reset).performClick(nil)
        XCTAssertEqual(KeyShortcut(of: newItem), moved, "New keeps its moved key")
        XCTAssertEqual(KeyShortcut(of: printItem), KeyShortcut("n"), "Print keeps Cmd+N")
        XCTAssertEqual(tab.refusal?.message, expected)
        XCTAssertTrue(tab.messageField.stringValue.hasSuffix(expected), tab.messageField.stringValue)

        tab.tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        tab.tableView.keyDown(with: try key(51, "\u{7F}"))
        XCTAssertEqual(KeyShortcut(of: newItem), moved, "Delete did not reset New either")
        XCTAssertEqual(KeyShortcut(of: printItem), KeyShortcut("n"))
        let stored = try XCTUnwrap(saved.persisted?[Defaults.keyboardShortcutsKey] as? [String: Any])
        XCTAssertEqual(Set(stored.keys), ["file.new", "file.exportPDF"])

        // Once Print lets go of Cmd+N, the reset works and the message goes.
        Shortcuts.set(nil, for: print, applyingTo: menu)
        tab.reload()
        tab.resetRow(try XCTUnwrap(tab.row(of: "file.new")))
        XCTAssertEqual(KeyShortcut(of: newItem), KeyShortcut("n"))
        XCTAssertNil(tab.refusal)
        XCTAssertEqual(tab.messageField.stringValue, "")
    }

    /// The standard text-editing keys are refused with the editing action's
    /// name (M9 review row 5); the same keys without the editing modifier,
    /// or with Cmd added to a Ctrl key, are not editing keys.
    func testTextEditingKeysAreRefusedWithTheActionsName() throws {
        let menu = MainMenu.build()
        let (_, save) = try command("file.save", in: menu)
        func key(_ value: Int) -> String { String(Character(UnicodeScalar(UInt32(value))!)) }
        let left = key(NSLeftArrowFunctionKey), right = key(NSRightArrowFunctionKey)
        let up = key(NSUpArrowFunctionKey), down = key(NSDownArrowFunctionKey)
        var keys: [(KeyShortcut, String)] = [
            (KeyShortcut("a", [.control]), "Move to Beginning of Line"),
            (KeyShortcut("e", [.control]), "Move to End of Line"),
            (KeyShortcut("b", [.control]), "Move Backward"), (KeyShortcut("f", [.control]), "Move Forward"),
            (KeyShortcut("n", [.control]), "Move Down"), (KeyShortcut("p", [.control]), "Move Up"),
            (KeyShortcut("k", [.control]), "Delete to End of Line"), (KeyShortcut("y", [.control]), "Yank"),
            (KeyShortcut("d", [.control]), "Delete Forward"), (KeyShortcut("h", [.control]), "Delete Backward"),
            (KeyShortcut("t", [.control]), "Transpose"), (KeyShortcut("o", [.control]), "Insert Line Break"),
            (KeyShortcut(left, [.command]), "Move to Beginning of Line"),
            (KeyShortcut(right, [.command]), "Move to End of Line"),
            (KeyShortcut(up, [.command]), "Move to Beginning of Document"),
            (KeyShortcut(down, [.command]), "Move to End of Document"),
            (KeyShortcut(left, [.option]), "Move Word Left"), (KeyShortcut(right, [.option]), "Move Word Right"),
            (KeyShortcut(up, [.option]), "Move to Beginning of Paragraph"),
            (KeyShortcut(down, [.option]), "Move to End of Paragraph"),
            (KeyShortcut("\u{08}", [.command]), "Delete to Beginning of Line"),
            (KeyShortcut("\u{7F}", [.command]), "Delete to Beginning of Line"),
            (KeyShortcut("\u{08}", [.option]), "Delete Word Backward"),
            (KeyShortcut(left, [.command, .shift]), "Select to Beginning of Line"),
        ]
        // Ctrl+A as the recorder hands it over from a real key press.
        if case let .candidate(recorded) = ShortcutRecorder.outcome(for: try self.key(0, "\u{01}", [.control])) {
            keys.append((recorded, "Move to Beginning of Line"))
        } else {
            XCTFail("the recorder did not read Ctrl+A")
        }
        for (shortcut, action) in keys {
            let refusal = Shortcuts.refusal(for: shortcut, command: save, in: menu)
            XCTAssertEqual(refusal?.message,
                           "\(shortcut.normalized.display) is the text-editing key for \u{201C}\(action)\u{201D}.",
                           shortcut.display)
            XCTAssertEqual(refusal?.keysText, shortcut.normalized.display)
        }
        XCTAssertNil(Shortcuts.refusal(for: KeyShortcut("a", [.control, .command]), command: save, in: menu))
        XCTAssertNil(Shortcuts.refusal(for: KeyShortcut(left, [.control, .command]), command: save, in: menu))

        // The Keyboard tab refuses it and keeps recording.
        let tab = makeTab(menu)
        tab.startRecording("file.save")
        tab.handle(.candidate(KeyShortcut("k", [.control])))
        XCTAssertTrue(tab.isRecording)
        XCTAssertEqual(tab.refusal?.message, "\u{2303}K is the text-editing key for \u{201C}Delete to End of Line\u{201D}.")
        XCTAssertEqual(KeyShortcut(of: try command("file.save", in: menu).0), KeyShortcut("s"))
        tab.endRecording()
    }

    func testRestoreDefaultsPutsEveryKeyBack() throws {
        let menu = MainMenu.build()
        let (item, print) = try command("file.exportPDF", in: menu)
        Shortcuts.set(KeyShortcut("p", [.command, .shift]), for: print, applyingTo: menu)
        Shortcuts.restoreDefaults(applyingTo: menu)
        XCTAssertEqual(KeyShortcut(of: item), KeyShortcut("p"))
        XCTAssertNil(saved.persisted?[Defaults.keyboardShortcutsKey])
    }

    func testRestoreAllDefaultsDropsTheShortcutsToo() throws {
        let menu = MainMenu.build()
        Shortcuts.set(KeyShortcut("y", [.command, .shift]), for: try command("file.new", in: menu).1, applyingTo: menu)
        Defaults.restoreAll()
        XCTAssertNil(saved.persisted?[Defaults.keyboardShortcutsKey])
    }

    /// Save As… is Duplicate's Option-key alternate only while their keys pair.
    func testSaveAsStaysAnAlternateOnlyWhileItPairsWithDuplicate() throws {
        let menu = MainMenu.build()
        let (saveAs, _) = try command("file.saveAs", in: menu)
        let (_, duplicate) = try command("file.duplicate", in: menu)
        XCTAssertTrue(saveAs.isAlternate)
        Shortcuts.set(KeyShortcut("d", [.command, .shift]), for: duplicate, applyingTo: menu)
        XCTAssertFalse(saveAs.isAlternate, "Save As… shows as its own item")
        Shortcuts.set(nil, for: duplicate, applyingTo: menu)
        XCTAssertTrue(saveAs.isAlternate)
    }

    // MARK: 4. Refusals

    func testClashNamesTheOtherCommand() throws {
        let menu = MainMenu.build()
        let (_, save) = try command("file.save", in: menu)
        let clash = Shortcuts.refusal(for: KeyShortcut("o"), command: save, in: menu)
        XCTAssertEqual(clash, .clash(KeyShortcut("o"), name: "Open\u{2026}", menuPath: "File"))
        XCTAssertEqual(clash?.message, "\u{2318}O is already used by \u{201C}Open\u{2026}\u{201D} in the File menu.")

        let inSubmenu = Shortcuts.refusal(for: KeyShortcut("f"), command: save, in: menu)
        XCTAssertEqual(inSubmenu?.message,
                       "\u{2318}F is already used by \u{201C}Find\u{2026}\u{201D} in the Edit > Find menu.")
        // Shift+Cmd+; is the same key press as Show Spelling and Grammar's Cmd+:.
        // (Changed on purpose: the press is read through the layout now, so the
        // recorder gives ":" with Cmd for Shift+Cmd+; on US.)
        guard case let .candidate(colon)? = ShortcutRecorder.outcome(for: try key(41, ";", [.command, .shift])) else {
            return XCTFail("Shift+Cmd+; was not recorded")
        }
        XCTAssertEqual(colon, KeyShortcut(":", [.command]))
        let shifted = Shortcuts.refusal(for: colon, command: save, in: menu)
        XCTAssertEqual(shifted?.message, "\u{2318}: is already used by \u{201C}Show Spelling and Grammar\u{201D} "
                       + "in the Edit > Spelling and Grammar menu.")
        // Its own key is no clash.
        XCTAssertNil(Shortcuts.refusal(for: KeyShortcut("s"), command: save, in: menu))
        XCTAssertNil(Shortcuts.refusal(for: KeyShortcut("y", [.command, .shift]), command: save, in: menu))
    }

    /// Items AppKit adds count too (Close All is Option+Cmd+W in the live menu).
    func testClashWithAnItemAppKitAddedNamesIt() throws {
        let live = try XCTUnwrap(NSApp.mainMenu)
        let (_, new) = try command("file.new", in: live)
        let refusal = Shortcuts.refusal(for: KeyShortcut("w", [.command, .option]), command: new, in: live)
        XCTAssertEqual(refusal?.message, "\u{2325}\u{2318}W is already used by \u{201C}Close All\u{201D} in the File menu.")
    }

    func testKeysMacOSKeepsAreRefused() throws {
        let menu = MainMenu.build()
        let (_, save) = try command("file.save", in: menu)
        for (shortcut, text) in [(KeyShortcut("\t", [.command]), "\u{2318}\u{21E5}"),
                                 (KeyShortcut(" ", [.command]), "\u{2318}Space"),
                                 (KeyShortcut("\u{1B}", [.command, .option]), "\u{2325}\u{2318}\u{238B}")] {
            let refusal = Shortcuts.refusal(for: shortcut, command: save, in: menu)
            XCTAssertEqual(refusal, .system(shortcut))
            XCTAssertEqual(refusal?.message, "\(text) is kept by macOS.")
        }
    }

    func testShortcutNeedsCommandOrControlUnlessAFunctionKey() throws {
        let menu = MainMenu.build()
        let (_, save) = try command("file.save", in: menu)
        for bare in [KeyShortcut("y", []), KeyShortcut("y", [.option]), KeyShortcut("y", [.shift, .option])] {
            XCTAssertEqual(Shortcuts.refusal(for: bare, command: save, in: menu), .needsModifier)
        }
        XCTAssertEqual(Shortcuts.Refusal.needsModifier.message,
                       "A shortcut needs \u{2318} or \u{2303}, unless it is a function key.")
        let f5 = KeyShortcut(String(Character(UnicodeScalar(UInt32(NSF5FunctionKey))!)), [])
        XCTAssertTrue(f5.isFunctionKey)
        XCTAssertEqual(f5.display, "F5")
        XCTAssertNil(Shortcuts.refusal(for: f5, command: save, in: menu))
        // Ctrl+J: Ctrl alone is enough (Ctrl+Y, used here before M9 review
        // row 5, is the text-editing key Yank now).
        XCTAssertNil(Shortcuts.refusal(for: KeyShortcut("j", [.control]), command: save, in: menu))
    }

    // MARK: 5. Names of keys

    func testDisplayNamesMatchTheMenuBar() {
        XCTAssertEqual(KeyShortcut("y", [.command, .shift]).display, "\u{21E7}\u{2318}Y")
        XCTAssertEqual(KeyShortcut(":", [.command]).display, "\u{2318}:")
        // (Changed on purpose: no US table, so Shift on ";" shows Shift, as the menu bar does.)
        XCTAssertEqual(KeyShortcut(";", [.command, .shift]).display, "\u{21E7}\u{2318};")
        // (Changed on purpose with the ";" line above: Shift shows as Shift.)
        XCTAssertEqual(KeyShortcut(".", [.command, .shift]).display, "\u{21E7}\u{2318}.")
        XCTAssertEqual(KeyShortcut("\u{1B}", [.option]).display, "\u{2325}\u{238B}")
        XCTAssertEqual(KeyShortcut("f", [.command, .control]).display, "\u{2303}\u{2318}F")
        XCTAssertEqual(KeyShortcut("1", [.command, .shift]).display, "\u{21E7}\u{2318}1")
        XCTAssertEqual(KeyShortcut.empty.display, "")
    }

    // MARK: 6. Recording key events

    private func key(_ keyCode: UInt16, _ characters: String, _ modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                                       windowNumber: 0, context: nil, characters: characters,
                                       charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode))
    }

    func testRecorderReadsKeyPresses() throws {
        XCTAssertEqual(ShortcutRecorder.outcome(for: try key(53, "\u{1B}")), .cancel)
        XCTAssertEqual(ShortcutRecorder.outcome(for: try key(51, "\u{7F}")), .remove)
        XCTAssertEqual(ShortcutRecorder.outcome(for: try key(117, String(Character(UnicodeScalar(UInt32(NSDeleteFunctionKey))!)))),
                       .remove)
        // Esc with Option is a candidate (Complete's own key), not Cancel.
        XCTAssertEqual(ShortcutRecorder.outcome(for: try key(53, "\u{1B}", [.option])),
                       .candidate(KeyShortcut("\u{1B}", [.option])))
        // Shift+Cmd+Y (kVK_ANSI_Y = 16) is "y" plus Shift: the layout's base key.
        XCTAssertEqual(ShortcutRecorder.outcome(for: try key(16, "Y", [.command, .shift])),
                       .candidate(KeyShortcut("y", [.command, .shift])))
        // Caps Lock and Fn are not part of a shortcut.
        XCTAssertEqual(ShortcutRecorder.outcome(for: try key(16, "y", [.command, .capsLock, .function])),
                       .candidate(KeyShortcut("y", [.command])))
        let f5 = String(Character(UnicodeScalar(UInt32(NSF5FunctionKey))!))
        XCTAssertEqual(ShortcutRecorder.outcome(for: try key(96, f5, [.function])), .candidate(KeyShortcut(f5, [])))
        let flags = try XCTUnwrap(NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: [.command, .shift],
                                                   timestamp: 0, windowNumber: 0, context: nil, characters: "",
                                                   charactersIgnoringModifiers: "", isARepeat: false, keyCode: 56))
        XCTAssertEqual(ShortcutRecorder.outcome(for: flags), .modifiers([.command, .shift]))
    }

    // MARK: 7. The Keyboard tab (mockup A, U4)

    private func makeTab(_ menu: NSMenu) -> KeyboardTabController {
        KeyboardTabController(menuBar: { menu })
    }

    /// One flat table: 6 menu rows, 5 Edit submenu rows, 72 commands (83
    /// rows; Tab 9 came in 1.2.2; 72 before 1.2.0's 2 View and 9 Window items; M9 had 69 before
    /// M11's New Tab, Show Previous Tab and Show Next Tab; the mockup's 70
    /// had Open Recent > Clear Menu, which AppKit owns).
    func testTabListsEveryCommandUnderAHeaderRowPerMenu() throws {
        let tab = makeTab(MainMenu.build())
        XCTAssertEqual(tab.rows.count, 83)
        let headers = tab.rows.compactMap { row -> String? in
            switch row {
            case let .menu(title): "menu " + title
            case let .submenu(title): "sub " + title
            case .command: nil
            }
        }
        XCTAssertEqual(headers, ["menu QuickEdit", "menu File", "menu Edit", "sub Find", "sub Spelling and Grammar",
                                 "sub Substitutions", "sub Transformations", "sub Speech", "menu Format", "menu View",
                                 "menu Window"])
        let names = tab.rows.compactMap { row -> String? in
            if case let .command(command, _) = row { command.name } else { nil }
        }
        XCTAssertFalse(names.contains("Clear Menu"))
        XCTAssertEqual(tab.tableView.numberOfRows, 83)
        XCTAssertTrue(tab.tableView.delegate?.tableView?(tab.tableView, isGroupRow: 0) ?? false)
        XCTAssertFalse(tab.tableView.delegate?.tableView?(tab.tableView, shouldSelectRow: 0) ?? true)
    }

    private func shortcutButton(_ tab: KeyboardTabController, _ id: String) throws -> NSView? {
        let row = try XCTUnwrap(tab.row(of: id))
        let cell = tab.tableView.view(atColumn: 1, row: row, makeIfNecessary: true)
        return cell?.subviews.first { $0.identifier == KeyboardTabController.shortcutButtonIdentifier(id) }
    }

    func testRecordingANewShortcutSavesAndAppliesIt() throws {
        let menu = MainMenu.build()
        let tab = makeTab(menu)
        tab.startRecording("file.new")
        XCTAssertTrue(tab.isRecording)
        XCTAssertEqual(tab.messageField.stringValue, KeyboardTabController.hintText)
        XCTAssertEqual((try shortcutButton(tab, "file.new") as? NSTextField)?.stringValue, "Type shortcut")
        tab.handle(.modifiers([.command, .shift]))
        XCTAssertEqual((try shortcutButton(tab, "file.new") as? NSTextField)?.stringValue, "\u{21E7}\u{2318}")
        tab.handle(.candidate(KeyShortcut("y", [.command, .shift])))
        XCTAssertFalse(tab.isRecording)
        XCTAssertEqual(tab.messageField.stringValue, "")
        let (item, _) = try command("file.new", in: menu)
        XCTAssertEqual(KeyShortcut(of: item), KeyShortcut("y", [.command, .shift]))
        let button = try XCTUnwrap(try shortcutButton(tab, "file.new") as? NSButton)
        XCTAssertEqual(button.title, "\u{21E7}\u{2318}Y")
        XCTAssertEqual(button.accessibilityLabel(), "Shortcut for New")
        // The row says it changed, and has a reset button that names the command.
        let row = try XCTUnwrap(tab.row(of: "file.new"))
        let name = tab.tableView.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView
        XCTAssertEqual(name?.textField?.stringValue, "New (changed)")
        let reset = tab.tableView.view(atColumn: 1, row: row, makeIfNecessary: true)?.subviews
            .first { $0.identifier == KeyboardTabController.resetButtonIdentifier("file.new") } as? NSButton
        XCTAssertEqual(reset?.accessibilityLabel(), "Reset New to its default shortcut")
        reset?.performClick(nil)
        XCTAssertEqual(KeyShortcut(of: item), KeyShortcut("n"))
        XCTAssertNil(saved.persisted?[Defaults.keyboardShortcutsKey])
    }

    func testClashIsRefusedAndTheMessageStays() throws {
        let menu = MainMenu.build()
        let tab = makeTab(menu)
        tab.startRecording("file.save")
        tab.handle(.candidate(KeyShortcut("o")))
        XCTAssertTrue(tab.isRecording, "recording goes on after a refusal")
        XCTAssertTrue(tab.messageField.stringValue.hasSuffix(
            "\u{2318}O is already used by \u{201C}Open\u{2026}\u{201D} in the File menu."), tab.messageField.stringValue)
        XCTAssertEqual(tab.refusal?.message,
                       "\u{2318}O is already used by \u{201C}Open\u{2026}\u{201D} in the File menu.")
        XCTAssertEqual(KeyShortcut(of: try command("file.save", in: menu).0), KeyShortcut("s"), "Save keeps its key")
        XCTAssertNil(saved.persisted?[Defaults.keyboardShortcutsKey])
        tab.handle(.cancel)
        XCTAssertFalse(tab.isRecording)
        XCTAssertEqual(tab.messageField.stringValue, "")
    }

    func testDeleteRemovesTheShortcutAndRestoreBringsItBack() throws {
        let menu = MainMenu.build()
        let tab = makeTab(menu)
        tab.startRecording("file.exportPDF")
        tab.handle(.remove)
        let (item, _) = try command("file.exportPDF", in: menu)
        XCTAssertTrue(KeyShortcut(of: item).isNone)
        // 1.3.0: the button asks first; answer Restore and let the reset run.
        let originalConfirm = SettingsWindowController.confirmRestore
        SettingsWindowController.confirmRestore = { _, _ in .alertFirstButtonReturn }
        defer { SettingsWindowController.confirmRestore = originalConfirm }
        tab.restoreButton.performClick(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(KeyShortcut(of: item), KeyShortcut("p"))
        XCTAssertEqual(tab.restoreButton.title, "Restore Keyboard Defaults")
    }

    /// U4: recording and reset work from the keyboard.
    func testReturnRecordsAndDeleteResetsTheSelectedRow() throws {
        let menu = MainMenu.build()
        let tab = makeTab(menu)
        let row = try XCTUnwrap(tab.row(of: "file.save"))
        tab.tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        tab.tableView.keyDown(with: try key(36, "\r"))
        XCTAssertEqual(tab.recordingID, "file.save")
        tab.handle(.candidate(KeyShortcut("y", [.command, .control])))
        XCTAssertEqual(KeyShortcut(of: try command("file.save", in: menu).0), KeyShortcut("y", [.command, .control]))
        tab.tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        tab.tableView.keyDown(with: try key(51, "\u{7F}"))
        XCTAssertEqual(KeyShortcut(of: try command("file.save", in: menu).0), KeyShortcut("s"))
    }

    /// WCAG contrast of `color` over `background` in `appearance` (alpha blended).
    private func contrast(_ color: NSColor, on background: NSColor, _ appearance: NSAppearance.Name) -> CGFloat {
        var ratio: CGFloat = 0
        NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
            func rgba(_ c: NSColor) -> [CGFloat] {
                let s = c.usingColorSpace(.sRGB)!
                return [s.redComponent, s.greenComponent, s.blueComponent, s.alphaComponent]
            }
            let bg = rgba(background), fg = rgba(color)
            let mixed = (0..<3).map { fg[$0] * fg[3] + bg[$0] * (1 - fg[3]) }
            func luminance(_ c: [CGFloat]) -> CGFloat {
                let l = c.map { $0 <= 0.03928 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
                return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]
            }
            let a = luminance(mixed), b = luminance(Array(bg[0..<3]))
            ratio = (max(a, b) + 0.05) / (min(a, b) + 0.05)
        }
        return ratio
    }

    /// The Keyboard tab's own text colors pass 4.5:1 (small text) on the
    /// window background and on the table's background, light and dark.
    func testKeyboardTabColorsHaveEnoughContrast() {
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            for background in [NSColor.windowBackgroundColor, .controlBackgroundColor] {
                for (name, color) in [("warning", KeyboardTabController.warningColor),
                                      ("dim", KeyboardTabController.dimTextColor), ("label", NSColor.labelColor)] {
                    let ratio = contrast(color, on: background, appearance)
                    XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(name) on \(background) in \(appearance.rawValue): \(ratio)")
                }
            }
        }
    }

    // MARK: 8. In the Settings window

    func testSettingsHasAKeyboardTabThatSizesTheWindow() throws {
        let controller = SettingsWindowController()
        controller.loadSettingsWindowIfNeeded()
        controllers.append(controller)
        let window = try XCTUnwrap(controller.window)
        let tabs = try XCTUnwrap(controller.tabView)
        XCTAssertEqual(tabs.tabViewItems.map(\.label), ["New Document", "Open and Save", "Keyboard"])
        let tab = try XCTUnwrap(controller.keyboardTab)
        let top = window.frame.maxY
        let small = window.frame.height
        tabs.selectTabViewItem(at: 2)
        // The Keyboard tab's keyboard loop: the table, Restore Keyboard
        // Defaults, the window's Restore All Defaults, the tab strip (M9
        // review row 4).
        let restoreAll = try XCTUnwrap(controller.restoreButton)
        XCTAssertTrue(tab.tableView.nextKeyView === tab.restoreButton)
        XCTAssertTrue(tab.restoreButton.nextKeyView === restoreAll)
        XCTAssertTrue(restoreAll.nextKeyView === tabs)
        XCTAssertTrue(tabs.nextKeyView === tab.tableView)
        XCTAssertGreaterThan(window.frame.height, small)
        XCTAssertEqual(window.frame.maxY, top, accuracy: 0.5, "the window keeps its top edge")
        XCTAssertEqual(window.contentView?.frame.width, 440)
        let keyboard = try XCTUnwrap(tabs.tabViewItems[2].view)
        for sub in keyboard.subviews {
            XCTAssertTrue(keyboard.bounds.contains(sub.frame), "\(sub) sticks out of the Keyboard tab")
        }
        tabs.selectTabViewItem(at: 0)
        XCTAssertEqual(window.frame.height, small, accuracy: 0.5)
    }

    /// Draws the Keyboard tab offscreen into build/shots/settings-keyboard*.png
    /// in the clash state of the mockup (Print… changed, Save refusing Cmd+O).
    func testRenderKeyboardTab() throws {
        let controller = SettingsWindowController()
        controller.loadSettingsWindowIfNeeded()
        controllers.append(controller)
        let window = try XCTUnwrap(controller.window)
        let tabs = try XCTUnwrap(controller.tabView)
        let tab = try XCTUnwrap(controller.keyboardTab)
        let folder = TestShots.folder // build.sh copies it to build/shots (M9 sandbox)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        tabs.selectTabViewItem(at: 2)
        let live = try XCTUnwrap(NSApp.mainMenu)
        let print = try command("file.exportPDF", in: live).1
        Shortcuts.set(KeyShortcut("p", [.command, .shift]), for: print, applyingTo: live)
        defer { Shortcuts.restoreDefaults(applyingTo: live) }
        tab.reload()
        tab.startRecording("file.save")
        tab.handle(.candidate(KeyShortcut("o")))
        for (name, appearance) in [("settings-keyboard-light", NSAppearance.Name.aqua), ("settings-keyboard", .darkAqua)] {
            window.appearance = NSAppearance(named: appearance)
            let frameView = try XCTUnwrap(window.contentView?.superview)
            frameView.layoutSubtreeIfNeeded()
            frameView.display()
            let rep = try XCTUnwrap(frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds))
            frameView.cacheDisplay(in: frameView.bounds, to: rep)
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try png.write(to: folder.appendingPathComponent("\(name).png"))
        }
        tab.endRecording()
    }

    // MARK: 9. Tab commands (M11)

    /// New Tab, Show Previous Tab and Show Next Tab have stable ids and
    /// their default keys, and a row each in the Keyboard tab.
    func testTabCommandsHaveIDsDefaultKeysAndRows() throws {
        let menu = MainMenu.build()
        let expected: [(String, String, KeyShortcut, String)] = [
            ("file.newTab", "New Tab", KeyShortcut("t", [.command]), "\u{2318}T"),
            ("window.previousTab", "Show Previous Tab", KeyShortcut("\t", [.control, .shift]), "\u{2303}\u{21E7}\u{21E5}"),
            ("window.nextTab", "Show Next Tab", KeyShortcut("\t", [.control]), "\u{2303}\u{21E5}"),
        ]
        let tab = makeTab(menu)
        for (id, name, shortcut, display) in expected {
            let (item, command) = try command(id, in: menu)
            XCTAssertEqual(command.name, name)
            XCTAssertEqual(command.defaultShortcut, shortcut, id)
            XCTAssertEqual(KeyShortcut(of: item), shortcut, id)
            XCTAssertEqual(shortcut.display, display, id)
            XCTAssertNotNil(tab.row(of: id), "no Keyboard row for \(id)")
            XCTAssertEqual((try shortcutButton(tab, id) as? NSButton)?.title, display, id)
        }
    }

    /// Ctrl+Tab and Ctrl+Shift+Tab are recorded as Tab plus the modifiers
    /// (key code 48), and they are neither keys macOS keeps nor
    /// text-editing keys, so a command may have them.
    func testRecorderTakesControlTabAndControlShiftTab() throws {
        XCTAssertEqual(ShortcutRecorder.outcome(for: try key(48, "\t", [.control])),
                       .candidate(KeyShortcut("\t", [.control])))
        // Shift+Tab types a back-tab character (U+0019); the key is still Tab.
        XCTAssertEqual(ShortcutRecorder.outcome(for: try key(48, "\u{19}", [.control, .shift])),
                       .candidate(KeyShortcut("\t", [.control, .shift])))
        let menu = MainMenu.build()
        let (_, next) = try command("window.nextTab", in: menu)
        let (_, previous) = try command("window.previousTab", in: menu)
        XCTAssertNil(Shortcuts.refusal(for: KeyShortcut("\t", [.control]), command: next, in: menu))
        XCTAssertNil(Shortcuts.refusal(for: KeyShortcut("\t", [.control, .shift]), command: previous, in: menu))
        XCTAssertNil(Shortcuts.textEditingAction(for: KeyShortcut("\t", [.control])))
        XCTAssertFalse(Shortcuts.systemReserved.contains { $0.matches(KeyShortcut("\t", [.control])) })
        // Given to the other one, it clashes by name.
        XCTAssertEqual(Shortcuts.refusal(for: KeyShortcut("\t", [.control]), command: previous, in: menu)?.message,
                       "\u{2303}\u{21E5} is already used by \u{201C}Show Next Tab\u{201D} in the Window menu.")
        // The Keyboard tab saves it.
        let tab = makeTab(menu)
        tab.startRecording("window.nextTab")
        tab.handle(.candidate(KeyShortcut("\t", [.control, .option])))
        XCTAssertEqual(KeyShortcut(of: try command("window.nextTab", in: menu).0), KeyShortcut("\t", [.control, .option]))
    }

    /// Updating from a version without tabs: a key the user already gave
    /// another command (Cmd+T to Print, Ctrl+Tab to Minimize) stays with
    /// it, and the new command gets no key. Its row is empty, and its
    /// reset is refused with the clash message until the other command
    /// lets go.
    func testSavedKeyOnAnotherCommandWinsOverANewDefault() throws {
        let command = NSEvent.ModifierFlags.command.rawValue
        let control = NSEvent.ModifierFlags.control.rawValue
        saved.store.set(["file.exportPDF": ["key": "t", "modifiers": Int(command)],
                         "window.minimize": ["key": "\t", "modifiers": Int(control)]],
                        forKey: Defaults.keyboardShortcutsKey)
        let menu = MainMenu.build()
        let (newTabItem, newTab) = try self.command("file.newTab", in: menu)
        let (nextItem, _) = try self.command("window.nextTab", in: menu)
        let (printItem, print) = try self.command("file.exportPDF", in: menu)
        let (minimizeItem, _) = try self.command("window.minimize", in: menu)
        XCTAssertTrue(KeyShortcut(of: newTabItem).isNone, "New Tab gets no key")
        XCTAssertTrue(KeyShortcut(of: nextItem).isNone, "Show Next Tab gets no key")
        XCTAssertEqual(KeyShortcut(of: printItem), KeyShortcut("t"))
        XCTAssertEqual(KeyShortcut(of: minimizeItem), KeyShortcut("\t", [.control]))
        XCTAssertEqual(KeyShortcut(of: try self.command("window.previousTab", in: menu).0),
                       KeyShortcut("\t", [.control, .shift]), "a key nobody took stays")
        XCTAssertEqual(Shortcuts.shortcut(for: newTab, overrides: Shortcuts.overrides()), .empty)

        let tab = makeTab(menu)
        XCTAssertEqual((try shortcutButton(tab, "file.newTab") as? NSButton)?.title, "")
        let expected = "\u{2318}T is already used by \u{201C}Export as PDF\u{2026}\u{201D} in the File menu."
        XCTAssertEqual(Shortcuts.resetRefusal(for: newTab, in: menu)?.message, expected)
        tab.resetRow(try XCTUnwrap(tab.row(of: "file.newTab")))
        XCTAssertEqual(tab.refusal?.message, expected)
        XCTAssertTrue(KeyShortcut(of: newTabItem).isNone)
        XCTAssertEqual(KeyShortcut(of: printItem), KeyShortcut("t"))

        // Once Print lets go of Cmd+T, New Tab has it again.
        Shortcuts.set(nil, for: print, applyingTo: menu)
        XCTAssertEqual(KeyShortcut(of: newTabItem), KeyShortcut("t"))
        XCTAssertEqual(KeyShortcut(of: printItem), KeyShortcut("p"))
    }

    // MARK: 8. Keyboard layouts (German, AZERTY, Russian, dead keys)

    func testGermanPlusRecordsAsCmdPlusAndFiresThere() throws {
        KeyLayout.current = .german
        let menu = MainMenu.build()
        let (saveItem, save) = try command("file.save", in: menu)
        guard case let .candidate(plus)? = ShortcutRecorder.outcome(for: try key(30, "+", [.command])) else {
            return XCTFail("Cmd++ was not recorded")
        }
        XCTAssertEqual(plus, KeyShortcut("+", [.command]))
        XCTAssertEqual(plus.display, "\u{2318}+")
        XCTAssertNil(Shortcuts.refusal(for: plus, command: save, in: menu))
        Shortcuts.set(plus, for: save, applyingTo: menu)
        // The menu item now holds the key AppKit matches for that same press.
        XCTAssertEqual(KeyShortcut(of: saveItem), plus)
    }

    func testGermanHashIsNotShiftCmd3() throws {
        KeyLayout.current = .german
        guard case let .candidate(hash)? = ShortcutRecorder.outcome(for: try key(42, "#", [.command])) else {
            return XCTFail("Cmd+# was not recorded")
        }
        XCTAssertEqual(hash, KeyShortcut("#", [.command]))
        XCTAssertNotEqual(hash, KeyShortcut("3", [.command, .shift]))
        XCTAssertEqual(hash.display, "\u{2318}#")
    }

    func testAZERTYCmdAmpersandClashesWithTab1() throws {
        KeyLayout.current = .azerty
        let menu = MainMenu.build()
        let (_, save) = try command("file.save", in: menu)
        let (_, tab1) = try command("window.tab1", in: menu)
        guard case let .candidate(ampersand)? = ShortcutRecorder.outcome(for: try key(18, "&", [.command])) else {
            return XCTFail("Cmd+& was not recorded")
        }
        XCTAssertEqual(ampersand, KeyShortcut("&", [.command]))
        let name = try XCTUnwrap(tab1.name.components(separatedBy: " \u{203A} ").last)
        XCTAssertEqual(Shortcuts.refusal(for: ampersand, command: save, in: menu)?.message,
                       "\u{2318}& is already used by \u{201C}\(name)\u{201D} in the Window menu.")
    }

    func testRussianCmdSKeyRecordsSAndClashesWithSave() throws {
        KeyLayout.current = .russian
        let menu = MainMenu.build()
        let (_, open) = try command("file.open", in: menu)
        guard case let .candidate(s)? = ShortcutRecorder.outcome(for: try key(1, "ы", [.command])) else {
            return XCTFail("Cmd+S-key was not recorded")
        }
        XCTAssertEqual(s, KeyShortcut("s", [.command]))
        XCTAssertEqual(Shortcuts.refusal(for: s, command: open, in: menu)?.message,
                       "\u{2318}S is already used by \u{201C}Save\u{201D} in the File menu.")
    }

    func testShiftCmdTabCmdBacktickShiftCmdSlashAndCtrlArrowsAreRefused() throws {
        let menu = MainMenu.build()
        let (_, save) = try command("file.save", in: menu)
        guard case let .candidate(shiftTab)? = ShortcutRecorder.outcome(for: try key(48, "\t", [.command, .shift])),
              case let .candidate(backtick)? = ShortcutRecorder.outcome(for: try key(50, "`", [.command])),
              case let .candidate(shiftSlash)? = ShortcutRecorder.outcome(for: try key(44, "?", [.command, .shift]))
        else { return XCTFail("the presses were not recorded") }
        XCTAssertEqual(Shortcuts.refusal(for: shiftTab, command: save, in: menu), .system(shiftTab))
        XCTAssertEqual(Shortcuts.refusal(for: backtick, command: save, in: menu), .system(backtick))
        XCTAssertEqual(Shortcuts.refusal(for: shiftSlash, command: save, in: menu), .system(shiftSlash))
        for arrow in [NSLeftArrowFunctionKey, NSRightArrowFunctionKey, NSUpArrowFunctionKey, NSDownArrowFunctionKey] {
            let shortcut = KeyShortcut(String(Character(UnicodeScalar(UInt32(arrow))!)), [.control])
            XCTAssertEqual(Shortcuts.refusal(for: shortcut, command: save, in: menu), .system(shortcut))
        }
    }

    func testDeadKeyGivesTheMessageAndKeepsRecording() throws {
        KeyLayout.current = .german
        let menu = MainMenu.build()
        let (_, save) = try command("file.save", in: menu)
        guard case let .candidate(dead)? = ShortcutRecorder.outcome(for: try key(33, "^", [.command])) else {
            return XCTFail("a dead key gave no outcome, so it would be swallowed silently")
        }
        XCTAssertTrue(dead.isNone)
        XCTAssertEqual(Shortcuts.refusal(for: dead, command: save, in: menu)?.message, "That key can't be a shortcut.")
        let tab = makeTab(menu)
        tab.startRecording("file.save")
        tab.handle(.candidate(dead))
        XCTAssertTrue(tab.isRecording)
        XCTAssertEqual(tab.refusal?.message, "That key can't be a shortcut.")
        tab.endRecording()
    }

    /// Shortcuts saved before this change (the base key with Shift, and
    /// German Cmd+= saved as "=" with Shift) still load and reach the menu.
    func testShortcutsSavedByAnOlderVersionStillLoad() throws {
        let cmdShift = Int(NSEvent.ModifierFlags([.command, .shift]).rawValue)
        saved.store.set(["file.save": ["key": ";", "modifiers": cmdShift],
                         "file.open": ["key": "=", "modifiers": cmdShift]],
                        forKey: Defaults.keyboardShortcutsKey)
        let menu = MainMenu.build()
        XCTAssertEqual(KeyShortcut(of: try command("file.save", in: menu).0), KeyShortcut(";", [.command, .shift]))
        XCTAssertEqual(KeyShortcut(of: try command("file.open", in: menu).0), KeyShortcut("=", [.command, .shift]))
    }

    // MARK: 9. Retired ids, unknown ids, reserved keys (round 2 audit)

    /// Print… (file.print) went in 1.3.0. Its saved Cmd+T moves to Export as
    /// PDF… when that has no saved key, so New Tab does not get Cmd+T back.
    /// A saved key on Export as PDF… wins, and the retired id is dropped.
    func testSavedPrintMovesToExportAsPDF() throws {
        let cmd = Int(NSEvent.ModifierFlags.command.rawValue)
        saved.store.set(["file.print": ["key": "t", "modifiers": cmd]], forKey: Defaults.keyboardShortcutsKey)
        let menu = MainMenu.build()
        XCTAssertEqual(KeyShortcut(of: try command("file.exportPDF", in: menu).0), KeyShortcut("t"))
        XCTAssertTrue(KeyShortcut(of: try command("file.newTab", in: menu).0).isNone, "Cmd+T is Export as PDF's now")
        XCTAssertNil(Shortcuts.overrides(in: saved.store)["file.print"])

        saved.store.set(["file.print": ["key": "t", "modifiers": cmd],
                         "file.exportPDF": ["key": "e", "modifiers": Int(NSEvent.ModifierFlags([.command, .shift]).rawValue)]],
                        forKey: Defaults.keyboardShortcutsKey)
        let again = MainMenu.build()
        XCTAssertEqual(KeyShortcut(of: try command("file.exportPDF", in: again).0), KeyShortcut("e", [.command, .shift]))
        XCTAssertEqual(KeyShortcut(of: try command("file.newTab", in: again).0), KeyShortcut("t"), "New Tab keeps Cmd+T")
        XCTAssertNil(Shortcuts.overrides(in: saved.store)["file.print"])
    }

    /// After the move, Reset on Export as PDF… sticks: the retired Print entry
    /// is gone from the store, so it cannot move back on the next read (final review).
    func testResetAfterThePrintMoveSticks() throws {
        let cmd = Int(NSEvent.ModifierFlags.command.rawValue)
        saved.store.set(["file.print": ["key": "t", "modifiers": cmd]], forKey: Defaults.keyboardShortcutsKey)
        let menu = MainMenu.build()
        let (item, export) = try command("file.exportPDF", in: menu)
        XCTAssertEqual(KeyShortcut(of: item), KeyShortcut("t"))
        Shortcuts.set(nil, for: export, store: saved.store, applyingTo: menu)
        XCTAssertEqual(KeyShortcut(of: item), KeyShortcut("p"), "Reset gave Export as PDF its Cmd+P")
        XCTAssertNil(saved.store.dictionary(forKey: Defaults.keyboardShortcutsKey)?["file.print"], "the retired id is still saved")
        XCTAssertEqual(KeyShortcut(of: try command("file.exportPDF", in: MainMenu.build()).0), KeyShortcut("p"), "the old key came back")
    }

    /// A saved id the menu does not have owns no key: it does not block the
    /// default, and Reset puts the default back in the menu, as it says.
    func testSavedUnknownIDDoesNotBlockADefaultAndResetTellsTheTruth() throws {
        saved.store.set(["file.bogus": ["key": "n", "modifiers": Int(NSEvent.ModifierFlags.command.rawValue)]],
                        forKey: Defaults.keyboardShortcutsKey)
        let menu = MainMenu.build()
        let (newItem, new) = try command("file.new", in: menu)
        XCTAssertEqual(KeyShortcut(of: newItem), KeyShortcut("n"), "New keeps Cmd+N")
        Shortcuts.set(KeyShortcut("y", [.command, .shift]), for: new, applyingTo: menu)
        let tab = makeTab(menu)
        tab.resetRow(try XCTUnwrap(tab.row(of: "file.new")))
        XCTAssertNil(tab.refusal)
        XCTAssertEqual(KeyShortcut(of: newItem), KeyShortcut("n"), "Reset puts Cmd+N back in the menu")
    }

    /// Shift+Cmd+` is typed "~" with Cmd, and macOS keeps it. Plain Cmd+/ is
    /// not reserved: only Shift+Cmd+/ ("?") is Help search.
    func testShiftCmdBacktickIsRefusedAndCmdSlashIsNot() throws {
        let menu = MainMenu.build()
        let (_, save) = try command("file.save", in: menu)
        guard case let .candidate(tilde)? = ShortcutRecorder.outcome(for: try key(50, "`", [.command, .shift])),
              case let .candidate(slash)? = ShortcutRecorder.outcome(for: try key(44, "/", [.command]))
        else { return XCTFail("the presses were not recorded") }
        XCTAssertEqual(Shortcuts.refusal(for: tilde, command: save, in: menu), .system(tilde))
        XCTAssertNil(Shortcuts.refusal(for: slash, command: save, in: menu))
    }
}

/// Fake keyboard layouts for the tests. Each key is keyed by its hardware key
/// code and gives (plain, shifted): the character with Cmd, and with Cmd+Shift.
private extension KeyLayout {
    static func fake(_ keys: [UInt16: (String, String)], spelling: [String: String] = [:]) -> KeyLayout {
        KeyLayout(character: { event, modifiers in
            guard let pair = keys[event.keyCode] else { return nil }
            return modifiers.contains(.shift) ? pair.1 : pair.0
        }, spelling: { spelling[$0] ?? $0 })
    }

    /// US: the keys the tests press (kVK_ANSI_*).
    nonisolated(unsafe) static let usFake = fake([
        0: ("a", "A"), 1: ("s", "S"), 16: ("y", "Y"), 18: ("1", "!"), 24: ("=", "+"), 41: (";", ":"),
        42: ("\\", "|"), 44: ("/", "?"), 50: ("`", "~"),
    ])
    /// German: "+" is unshifted on the key US types "=" on; "#" is unshifted; "^" is a dead key.
    nonisolated(unsafe) static let german = fake([0: ("a", "A"), 30: ("+", "*"), 33: ("", "\u{00B0}"), 42: ("#", "'")])
    /// AZERTY: the 1 key types "&" unshifted, and the US spelling "1" is typed there.
    nonisolated(unsafe) static let azerty = fake([18: ("&", "1")], spelling: ["1": "&"])
    /// Russian: the S key types "ы", and a Cmd shortcut reads the Latin "s".
    nonisolated(unsafe) static let russian = fake([1: ("s", "S")])
}

/// Stands in for every menu action while a key event goes through a menu.
@MainActor
private final class MenuActionSpy: NSObject {
    private(set) var ran: NSMenuItem?
    @objc func ran(_ sender: NSMenuItem) { ran = sender }
}
