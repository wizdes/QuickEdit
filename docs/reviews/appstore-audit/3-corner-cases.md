# Audit 3: editing corner cases (Fable, 2026-12-09). Paths under QuickEdit/.
E1 HIGH resize while zoomed saves size divided by zoom; new windows open huge/off screen (DWC.swift:993-1014; TextViewFactory.swift:64-71; DWC.swift:109). Fix: don't divide by scale (or skip save when magnification != 1); test at 0.25 and 2.0.
E2 MEDIUM negative PlainTextEncoding / PlainTextEncodingForWrite default crashes open, Settings, Save (TextDocument.swift:362,1066; SettingsWindowController.swift:423). Fix: UInt(exactly:) shared helper, fall back.
E3 MEDIUM Select Line rejects the empty last line the gutter numbers ("a\n" line 2; empty doc line 1) (LinePanelController.swift:243-246,294-299). Fix: empty range at end; tests.
E4 MEDIUM WidthInChars/HeightInChars and big fonts unbounded; windows bigger than screen (TextViewFactory.swift:67-70; SWC.swift:388-389). Fix: clamp to screen visibleFrame.
E5 LOW line numbers/map menu enabled in Wrap to Page (dup U3).
E6 LOW fast repeated zoom lands off-grid (ScalingScrollView.swift:41-59). Fix: keep target scale.
E7 LOW Return in CR/CRLF file replaces only first of several selections (DWC.swift:873-882).
E8 LOW map counts UTF-16 units as columns (DocumentMapView.swift:295-310). Accept.
Uncertain: storage.string as NSString cost per edit (LineIndex.swift:181,350; DocumentMapView.swift:163); U+0085 gutter; Cmd+. ; file dropped on text inserts path.
