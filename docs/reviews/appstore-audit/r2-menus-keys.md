# Round 2 review: menus, settings, keys (Fable, 2026-12-09)
R2M1 BLOCKER 7 tests still use file.print (ShortcutTests.swift:43,63,161,251,473-475,576,658; ContrastTests.swift:288); id count 73 -> 72.
R2M2 MEDIUM custom key on Revert to Saved dead while hidden (MainMenu.swift:97,336-340). Fix: allowsKeyEquivalentWhenHidden.
R2M3 MEDIUM leftover saved file.print override still owns its key (Shortcuts.swift:285-291,385-388; SWC.swift:1088-1102); Reset lies. Fix: ignore ids not in menu; migrate file.print -> file.exportPDF.
R2M4 MEDIUM hidden Cmd++ Zoom In vs saved "="+Shift; key can't be assigned or freed (MainMenu.swift:213-217; Shortcuts.swift:400-415). Fix: hidden item follows view.zoomIn and yields to any command holding the key; skip in clash check for zoomIn.
R2M5 MEDIUM AZERTY clash only with fake layout; shipped spelling is identity (Shortcuts.swift:13-15,51-55).
R2M6 LOW Shift+Cmd+` not refused ("~"); plain Cmd+/ wrongly refused (Shortcuts.swift:157-182).
R2M7 LOW contentMinSize computed once before gutter/map state; not capped to screen (DWC.swift:94,715-721,640-660).
R2M8 LOW screen clamp uses wrong screen, origin not moved (DWC.swift:705-709,116-121).
R2M9 LOW Actual Size dead in find bar while zoom in/out work; also when user moved it to another key (MainMenu.swift:205-208,355-370).
R2M10 LOW upgraders' custom Print key lost (MainMenu.swift:104). Fix with R2M3 migration.
R2M11 LOW Restore All can queue two sheets; Keyboard tab restore wipes shortcuts unasked (SWC.swift:522-524,1105-1110).
R2M12 LOW "has N lines" counts per line on main thread (LinePanelController.swift:173,277-288).
R2M13 LOW dead local (SWC.swift:421).
Uncertain: IncreaseContrast.isOn uses MainActor.assumeIsolated inside a dynamic colour provider (LineNumberRulerView.swift:9-13,38-42) -> trap if resolved off main; no live toggle observer; Revert ordering; subtitle hidden in full screen.
