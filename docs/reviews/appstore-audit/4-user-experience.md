# Audit 4: user experience for a stranger (Fable, 2026-12-09). Paths under QuickEdit/.
X1 BLOCKER _setMenuName: (dup) -> FIXED M1.
X2 HIGH Print… opens PDF Save panel; checkbox "Print header and footer" (dup A1-F3). Fix: rename "Export as PDF…"/remove, or real printing.
X3 HIGH public.data files (.gitignore, /etc/hosts, sshd_config, .conf, .lock, README) can't save in place (DocumentController.swift:31-38; TextDocument.swift:805-807). TextEdit sets fileType after read (reference/apple/Document.m:236). Fix: typeForContents -> plainTextType for regular files; test open README + .saveOperation same URL. (dup A1-F4)
X4 HIGH Settings font change doesn't apply to open windows; note points to a Format menu that lacks font items (SettingsWindowController.swift:184,536-539). Fix: apply font/tab stops to open windows, or say "Applies to new windows".
X5 MEDIUM lossy alert says "formatting" (TextDocument.swift:1212-1227,1662-1669). Fix: "Some characters in this file could not be read. Saving will replace them permanently."
X6 MEDIUM Windows-1252/Shift-JIS open as Mac Roman garbage, no notice (PlainTextIO.swift:166-175). Fix: try Windows-1252 before Mac Roman; show encoding; Reopen with Encoding.
X7 MEDIUM Cmd+0 is Last Tab, Cmd+. is Actual Size (dup U5). Fix: Cmd+0 Actual Size, Cmd+9 Last Tab, free Cmd+.
X8 MEDIUM file dropped on text inserts its path (TextViewFactory.swift:242-252). Fix: open dropped files; Option inserts path.
X9 MEDIUM Save As/Duplicate of .md/.json proposes .txt (TextDocument.swift:809-812,1142-1148). Fix: keep current extension.
X10 MEDIUM "Meeting 3.5" saved with no .txt (PlainTextExtensionPanelDelegate.swift:33-36,48). Fix: add .txt unless extension is a known UTType.
X11 MEDIUM read-only large file explained only in title (DWC.swift:295-320,933-941). Fix: banner / message on first refused key.
X12 MEDIUM Help menu empty. Fix: QuickEdit Help item -> support page/bundled help.
X13 MEDIUM first launch shows no value (4.2 risk): line numbers off, empty map (Defaults.swift:121-123). Fix: line numbers on by default; status bar (line, column, encoding, line ending); lead store text with value.
X14 MEDIUM paper size can't be changed (Defaults.swift:63-69,119). Fix: paper size pop-up in PDF Save accessory.
X15 MEDIUM Open With on a huge binary decodes whole file, no cancel (PlainTextIO.swift:171,231-238). Fix: ask first above read-only limit for non-UTF-8.
X16 MEDIUM Restore All Defaults no confirm (dup U6).
X17 LOW hand resize silently rewrites Window Size setting; no text explains (DWC.swift:993-1001).
X18 LOW blank untitled with undo history closes without asking (TextDocument.swift:227-231,265-272). Fix: ask unless undo stack empty too.
X19 LOW Shift+Cmd+W = Wrap to Page (MainMenu.swift:205).
X20 LOW zoom doubles; not saved (dup U19).
X21 LOW Window menu 10 tab items (dup U12).
X22 LOW two Revert items (dup).
X23 LOW Select Line message (dup U17).
X24 LOW decode failure dead-end alert (TextDocument.swift:434-440). Fix: recovery text.
X25 LOW -QEOpenPath in Release (dup A1-F7).
Uncertain: German layout Cmd+= ("=" is Shift+0); slow opens no progress; quit path.
