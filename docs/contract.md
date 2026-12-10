# Contract: App Store prep (1.3.0)

- Version: MARKETING_VERSION 1.3.0. Bundle ID dev.yili.QuickEdit (same as the DMG). Team 8Q5V8XK85Y.
- `./build.sh appstore` : Release archive signed for the Mac App Store when "Apple Distribution" and "3rd Party Mac Developer Installer" (or "Mac Installer Distribution") identities exist; makes builds/QuickEdit-<version>-appstore.pkg via `xcodebuild -exportArchive` with `scripts/ExportOptions-appstore.plist` (method app-store-connect, destination export). Without the identities it builds the archive unsigned-for-store and says which identity is missing, exit 2.
- App Store build setting: Swift flag `-D APPSTORE` in a `ReleaseAppStore`-free way: build.sh passes `OTHER_SWIFT_FLAGS='$(inherited) -D APPSTORE'`. Code under `#if APPSTORE` never calls anything private.
- `scripts/appstore-check.sh <path-to-.app>` : static checks, exit 0 only when all pass: entitlements exactly sandbox + user-selected read-write; no private selector strings from the list in the script (`_setMenuName:` etc.) in the binary; PrivacyInfo.xcprivacy present; Info.plist has LSApplicationCategoryType, CFBundleShortVersionString 1.3.0, ITSAppUsesNonExemptEncryption false; icon in Assets.car; no test hooks reachable (TestHooks only when a launch flag the store build ignores).
- `QuickEdit/Resources/PrivacyInfo.xcprivacy` : NSPrivacyTracking false; no collected data; accessed API types: UserDefaults CA92.1, file timestamp C617.1 (only those the code uses, with reasons).
- Open Recent: one Open Recent item in File without `_setMenuName:`. Test: `MainMenuTests.testRealFileMenuHasOneOpenRecent` keeps passing.
- Shell tests: `bench/tests/appstore-check-test.sh`.
