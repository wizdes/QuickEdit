# Audit 1: App Store rules and packaging (Fable, 2026-12-09)
F1 BLOCKER private _setMenuName: (MainMenu.swift:83) -> FIXED in M1 (805590b)
F2 HIGH no App Store build path -> m1-appstore-build
F3 HIGH File > Print… (Cmd+P) shows a PDF Save panel, never prints (MainMenu.swift:115, TextDocument.swift:1316-1350). Fix: remove Print… in store build, or add com.apple.security.print and print.
F4 HIGH extension-less / unknown-extension files (Makefile, .gitignore, .env) open as public.data Viewer and cannot be saved in place; Save As suggests .txt (DocumentController.swift:20-37, TextDocument.swift:805-812, Info.plist:62-75). Fix: after clean decode set fileType public.plain-text.
F5 MEDIUM build number = git commit count; can repeat or go down (build.sh:33). Fix: always-rising store build number (UTC timestamp).
F6 MEDIUM icon only .icon; may need ICNS fallback (ITMS-90236). Fix: Validate App; add classic AppIcon if needed.
F7 MEDIUM -QEOpenPath (AppDelegate.swift:4-33) and QUICKEDIT_LAUNCH_LOG/FASTPAD_LAUNCH_LOG (LaunchStamp.swift) ship in Release. Fix: #if DEBUG or bench flag.
F8 LOW no privacy manifest -> FIXED in M1
F9 LOW ITSAppUsesNonExemptEncryption missing -> FIXED in M1
F10 LOW container-migration.plist dead weight in store build (keep for DMG).
F11 LOW Help menu empty. Fix: item opening product page.
F12 LOW CFBundleTypeName raw ids "public.plain-text". Fix: "Plain Text Document", "Text Document".
F13 LOW LSHandlerRank Default on public.plain-text may grab .txt. Fix: Alternate.
F14 LOW two Revert items (MainMenu.swift:105-106). Fix: remove hand-built one.
F15 LOW stderr logs full paths. No fix needed.
Uncertain: speech may be silent in sandboxed Release (test fails 0/6); stale-clone cleanup with two copies running (LargeFileOriginal.swift:133-178); app name "QuickEdit" may be taken.
