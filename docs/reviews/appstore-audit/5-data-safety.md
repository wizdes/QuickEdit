# Audit 5: data safety (Fable, 2026-12-09). Paths under QuickEdit/.
D1 BLOCKER _setMenuName: (dup) -> FIXED M1.
D2 HIGH public.data files can't save in place; Cmd+S -> Save panel, "Makefile.txt" (dup A1-F4/X3).
D3 HIGH Settings "Opening files" encoding overrides the encoding tag on QuickEdit's own autosave and Duplicate files: Shift JIS default + UTF-8 CJK untitled -> restore fails/garbles; Windows Latin 1 default + Duplicate "café" -> "cafÃ©" (TextDocument.swift:135-141,368-393; PlainTextIO.swift:158-161). Fix: no Open panel choice -> read com.apple.TextEncoding tag before default; or own autosave/duplicates by tag only.
D4 MEDIUM after a failed reload, fileModificationDate set anyway; next keystroke autosaves over other app's version without asking (TextDocument.swift:620-624,691-698). Fix: don't update date on failed reload; test.
D5 MEDIUM untitled legacy-encoding doc gets no fit check; every autosave throws; crash loses text (TextDocument.swift:1179-1183,977-983). Fix: autosave-elsewhere as UTF-8 when it doesn't fit, or run fit check for untitled non-Unicode.
D6 MEDIUM wrong-encoding opens silent; encoding never shown (PlainTextIO.swift:162-171). Fix: show encoding; warn on fallback. (with X6)
D7 MEDIUM multi-GB non-UTF-8 file OOM kills app, other windows lose up to 30 s typing (PlainTextIO.swift:171,231). Fix: refuse/ask over read-only limit for non-UTF-8. (dup X15)
D8 LOW lossy alert says "formatting"; loadedLossily follows Save As to a new file (TextDocument.swift:1662-1669,847-848,1236-1238).
D9 LOW blank-untitled closes with text still in Undo (dup X18). Fix: blank only if undo manager can't undo.
D10 LOW clone copies locked flag/mode; clone folder can't be removed (LargeFileOriginal.swift:59-61,93-96,121-128,171-176). Fix: chflags 0 / chmod u+rw after clonefile.
D11 LOW files <50 MB decoded from live mmap: truncation SIGBUS; rewrite race -> U+FFFD not lossy (TextDocument.swift:386; PlainTextIO.swift:167; LargeFileText.swift:36). Fix: read small files without mapping.
D12 LOW pendingWriteFormat shared state; queued saves can swap encodings (TextDocument.swift:850,863,916). Fix: capture format per save.
Uncertain: PDF export to another volume (TextDocument.swift:1522-1523 uses parent folder); Versions drop encoding tag; two running copies remove clones; keys dropped during deferred reload.
