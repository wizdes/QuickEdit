# Round 2 review: App Review pass (Fable, 2026-12-09)
R2A1 BLOCKER privacy policy URL https://yili.dev/projects/quickedit/privacy/ is 404 -> M4 deploy.
R2A2 HIGH no screenshots at 1280x800/1440x900/2560x1600/2880x1800 -> M4.
R2A3 HIGH yili.dev page describes 1.2.3 DMG and Print (⌘P); README.md:26 too -> M4.
R2A4 MEDIUM listing links line numbers/map with large files; both off over 50 MB -> listing wording.
R2A5 MEDIUM "1 GB" only for UTF-8; limit is 512 MiB -> listing wording.
R2A6 MEDIUM store-signed pkg never checked; export never run -> run check on exported app; validate before upload (user step until certs exist).
R2A7 MEDIUM no privacy link in app -> Help > Privacy Policy.
R2A8 LOW TextDocument.swift:1406 error text names File > Print… -> Export as PDF….
R2A9 LOW listing "any menu command" over-claims -> "almost every".
R2A10 LOW review notes: open a long file first.
R2A11 LOW What's New not shown for a first version -> mark for later.
R2A12 LOW "Apple Intelligence Writing Tools" tooltip (SWC.swift:246) -> "Writing Tools".
R2A13 LOW NSFixedPitchFont global-domain read (TextViewFactory.swift:20-23) vs CA92.1.
R2A14 LOW NSShowAppCentricOpenPanelInsteadOfUntitledFile key (Defaults.swift:139).
R2A15 LOW keywords "code","notes" stretch; Developer Tools category -> dotfiles, config; Utilities.
Uncertain: speech silent in sandbox; 12-digit build number > 2^32; icon validation; Open With for all files; name.
