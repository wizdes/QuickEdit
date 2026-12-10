# Done: QuickEdit 1.3.0 App Store prep (branch build/appstore, base 1fa8c56 = v1.2.3)

Spec (user, 2026-12-09): prep QuickEdit for the Mac App Store. 1) thorough bug audit with several adversarial reviews (UI, UX, corner cases, ...); 2) fix the issues and iterate; 3) prep the submission notes. Decisions: free; macOS 27 only; Claude preps, the user makes certificates and uploads; thorough audit; also release 1.3.0 as a DMG and update the yili.dev page.

Built:
- M1: private API _setMenuName: removed (AppKit adds Open Recent); PrivacyInfo.xcprivacy; ITSAppUsesNonExemptEncryption; version 1.3.0; `./build.sh appstore` (archive, store signing and pkg export when certs exist, UTC build number, no notarizing) and scripts/appstore-check.sh with shell tests.
- Audit: 6 Fable reviewers (docs/reviews/appstore-audit/1..6). M2 fixed every HIGH and most MEDIUM: save in place for extension-less files, own autosave/duplicate encoding, window min size / zoom / screen clamp, Select Line end, menus (Print removed, Export as PDF Cmd+P, one Revert, Help, Cmd++ zoom, Cmd+. only in text), shortcut recorder for non-US layouts, Settings (confirm restore, wording, VoiceOver), document safety (failed reload, legacy autosave, lossy text, blank-with-undo, Save As extension, 512 MB non-UTF-8 refusal), view polish (subtitle notes, map a11y, contrast, reduce motion), store build flags.
- Round 2: 3 reviewers (r2-*.md) found regressions; fixed: .txt rule keeps real extensions, binary files stay Viewer (NUL / non-UTF-8 sniff), large-file failed reload date, refusal for any non-UTF-8 encoding, Save To keeps lossy flag, blank rule by "ever had text", duplicate keeps extension; old saved Print key migrates to Export as PDF; hidden Cmd++ yields; Revert key works hidden; reserved keys; Help > Privacy Policy; min size follows gutter; confirm guards; contrast off-main safe.
- Submission kit: docs/appstore/listing.md, screenshots (docs/appstore/screenshots), web drafts docs/appstore/web (privacy page, 1.3.0 product page).

Not done: UI tests (screen locked); store-signed export (no certs yet); 2 gutter tests fail on v1.2.3 too with the screen locked (POST_MVP.md).
