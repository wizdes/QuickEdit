GOAL: Get QuickEdit ready for the Mac App Store: audit it hard, fix what the audit finds, and hand the user a signed build plus every note the submission form asks for.

Decisions (user, 2026-12-09): free; macOS 27 only (arm64); Claude preps, the user makes the certificates and app record and uploads; thorough audit (6 adversarial reviewers, fix blockers and high, second review round on the fixes). Version 1.3.0.

## Milestones
M1 Audit and known blockers | TRY: 1 open the audit page and read the ranked findings; 2 build with `./build.sh appstore` and open the app; 3 File > Open Recent shows once, and `scripts/appstore-check.sh` passes | SHOW: audit page, builds/QuickEdit-appstore app | NOT: fixes for audit findings | BUDGET: 120
M2 Fix round 1 (blockers and high findings) | TRY: 3 repro steps from the audit page, each now fixed | SHOW: fixes page with before/after | NOT: medium/low findings unless cheap | BUDGET: 210
M3 Second review and fix round 2, full suite | TRY: 1 read the second-round page; 2 run the 1.3.0 build; 3 try the 3 riskiest fixes | SHOW: page, full test result | NOT: a third round | BUDGET: 150
M4 Submission kit | TRY: 1 open the submission page; 2 copy the metadata into App Store Connect; 3 follow the upload steps | SHOW: page with metadata, screenshots, privacy answers, review notes, upload steps; privacy and support page on yili.dev | NOT: the upload itself | BUDGET: 120
M4 also: release 1.3.0 as a notarized DMG on GitHub and update the yili.dev page download (user, 2026-12-09).

## Not in this version
- Lower macOS versions, Intel builds, paid tiers or tips, auto-update (Sparkle cannot ship in the App Store anyway).
- The upload, certificates and App Store Connect record (user steps).
