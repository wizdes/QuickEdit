# Audit 2: UI and visual (Fable, 2026-12-09). Paths under QuickEdit/.
U1 HIGH Print… (Cmd+P) opens PDF Save panel (dup of A1-F3).
U2 HIGH no window minimum size; tiny hand resize saved as size for new windows (DocumentWindowController.swift:82-84, 993-1014; DocumentMapView.swift:441-445). Fix: contentMinSize ~20 cols x 5 lines + gutter + map; don't save below it.
U3 MEDIUM Show Line Numbers / Show Document Map dead in Wrap to Page (DWC.swift:630-632, MainMenu.swift:364-377). Fix: validateMenuItem false when hasMultiplePages.
U4 MEDIUM Customize Encodings buttons regular size in small frames, truncation (EncodingManager.swift:183-193). Fix: controlSize .small + small font or sizeToFit.
U5 MEDIUM Cmd+. = Actual Size steals Cancel; Cmd+0 = Last Tab vs TextEdit Actual Size (MainMenu.swift:214, 250-253). Fix: Cmd+0 Actual Size, Cmd+9 last tab (Safari).
U6 MEDIUM Restore All Defaults wipes shortcuts/font/size with no confirm (SettingsWindowController.swift:135-139, 515-528). Fix: confirm alert.
U7 MEDIUM find bar and scroller stop short of the map (DocumentMapView.swift:441-445; TextViewFactory.swift:139).
U8 LOW large-file notes in window title (show in tabs) -> use window.subtitle (DWC.swift:262,295-320).
U9 LOW first click on background window map scrolls (DocumentMapView.swift:96) -> acceptsFirstMouse false.
U10 LOW map has no empty state/separator (DocumentMapView.swift:157-160).
U11 LOW Settings has line numbers checkbox but no map checkbox (SettingsWindowController.swift:250-258).
U12 LOW Window menu always shows Tab 1-9 + Last Tab greyed (MainMenu.swift:250-256) -> hide when invalid.
U13 LOW no Close Window / Close All with tabs (MainMenu.swift:93) -> Opt alternate Close All.
U14 LOW low contrast "(changed)" on selected Keyboard row (SettingsWindowController.swift:687-691,898-904,949).
U15 LOW Keyboard message field clips 2nd line (SWC.swift:788-789) -> 30 pt.
U16 LOW wording: "preferences" tooltip, "..." vs "…", "When Saving a File:" colon, sentence-case buttons, "line number" a11y label (SWC.swift:139,207,273; EncodingManager.swift:184-186; MainMenu.swift:153; LinePanelController.swift:66).
U17 LOW Select Line "Invalid line specification" for valid number past end (LinePanelController.swift:58,176-181) -> "This document has N lines".
U18 LOW light icon nearly blank at 16 px; no tinted check (QuickEdit.icon/icon.json).
U19 LOW zoom not restored (DWC.swift:764-773).
U20 LOW gutter numbers centered not baseline (LineNumberRulerView.swift:183-184).
U21 LOW two Revert items (dup A1-F14).
Uncertain: Esc in full screen leaves full screen (STATE.md M11); Share for untitled on macOS 27; Settings tab strip blank in shots; fixed TextEdit-nib frames may clip on 27; empty Help menu.
