# Round 2 review: file and save changes (Fable, 2026-12-09)
R2F1 HIGH ".txt" appended to undeclared real extensions on Save/Save As (app.conf -> app.conf.txt, main.rs -> main.rs.txt) (PlainTextExtensionPanelDelegate.swift:36-55; TextDocument.swift:1194-1199). Dynamic UTTypes on this Mac: conf rs go env lock tex bib lua cs kt vue bat ps1 srt properties gradle org rst bak.
R2F2 HIGH binary public.data files (png, zip, pdf, Mach-O) now editable in place; Mac Roman fallback round-trips so no lossy alert; one keystroke autosaves into the binary (DocumentController.swift:39; PlainTextIO.swift:184,244-251).
R2F3 MEDIUM large-file failed reload: second event (.stillUndecodable) sets fileModificationDate (TextDocument.swift:715-717, 584-587, 697-698).
R2F4 MEDIUM 512 MB refusal skipped when an encoding is preferred or tagged (PlainTextIO.swift:165-178).
R2F5 LOW Save To clears lossy flag while document stays on the lossy file (TextDocument.swift:884-887; DocumentSafetyTests.swift:110-121).
R2F6 LOW any keystroke (Space) makes a blank untitled window ask on close; quit restores it (TextDocument.swift:247-249).
R2F7 LOW fileNameExtension change (a199007) has no test that fails if reverted.
R2F8 LOW Duplicate of README.md then Save -> "README copy.txt"; Save As of Makefile adds .txt (TextDocument.swift:1195).
R2F9 LOW Save panel still bridges whole large text before the guard (TextDocument.swift:1177-1179,1134-1138).
R2F10 LOW lossy alert text wrong when chars were read but don't re-encode identically (TextDocument.swift:1723).
