# Audit 6: keyboard, accessibility, threads (Fable, 2026-12-09). Paths under QuickEdit/.
K1 BLOCKER _setMenuName: (dup) -> FIXED M1.
K2 HIGH recorder normalizes punctuation/digits through a US table: German Cmd++ saved as Shift+Cmd+=, Cmd+# as Shift+Cmd+3; AZERTY clash missed (Support/Shortcuts.swift:36-53,250; Window/ShortcutRecorder.swift:55-58). Fix: use event's own layout.
K3 HIGH (plausible) recorder reads key with Cmd removed: Russian records Cmd+ы (never fires); Dvorak-QWERTY⌘ wrong clash (ShortcutRecorder.swift:55-58). Fix: characters(byApplyingModifiers: [.command]).
K4 MEDIUM Zoom In only "=": none on ISO Cmd++, keypad + (MainMenu.swift:215-216). Fix: hidden second item "+" with allowsKeyEquivalentWhenHidden.
K5 MEDIUM outside change to file <=50 MB read/decoded/compared on main thread (TextDocument.swift:609-647).
K6 MEDIUM revert of 50-512 MB file on main thread (TextDocument.swift:770-774).
K7 MEDIUM Save As panel on large file copies text twice on main thread (TextDocument.swift:1067,1084,1124,1126). Fix: length check first; NSString.
K8 MEDIUM VoiceOver keeps old refusal in Keyboard message (SettingsWindowController.swift:1071-1099). Fix: setAccessibilityValue(nil).
K9 MEDIUM Customize Encodings reloadData on each toggle loses focus; no Space toggle (EncodingManager.swift:91-94,204-214).
K10 MEDIUM document map dead VoiceOver element (DocumentMapView.swift:85-88,335-358). Fix: setAccessibilityElement(false).
K11 LOW own colors ignore Increase Contrast (LineNumberRulerView.swift:24-28; SWC.swift:678-700; DocumentMapView.swift:164-174).
K12 LOW Reduce Motion ignored for zoom animation and Settings tab resize (ScalingScrollView.swift:41-47; SWC.swift:466).
K13 LOW gutter doesn't redraw on backing scale change (LineNumberRulerView.swift:86-89). Fix: viewDidChangeBackingProperties.
K14 LOW line numbers don't grow with zoom (LineNumberRulerView.swift:102-105).
K15 LOW recorder accepts Shift+Cmd+Tab, Cmd+`, Shift+Cmd+/, Ctrl+arrows (Shortcuts.swift:165-169,357-362).
K16 LOW Cmd+. resets zoom behind panels/find bar (MainMenu.swift:214). Fix: validate only when doc text view is first responder.
K17 LOW Shift+Cmd+W = Wrap to Page (dup X19).
K18 LOW menu observer MainActor.assumeIsolated traps if menu touched off main (TabBarRule.swift:195-202). Fix: guard Thread.isMainThread.
K19 LOW recorder swallows dead keys silently (ShortcutRecorder.swift:55-62,110-111).
K20 LOW Keyboard table reloads on every defaults change (SWC.swift:171-174,446,822-830).
K21 LOW recorder tests depend on machine layout (ShortcutTests.swift:346-372).
Uncertain: Cmd+digit on AZERTY; undo during large background reload; savePanel flag after close sheet; double reload in presentedItemDidChange; spoken shortcut glyphs.
