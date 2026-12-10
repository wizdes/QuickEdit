#!/bin/bash
# Checks for build.sh behavior that needs no Xcode run (M1 review row 11).
#   bench/tests/build-sh-test.sh
# Uses fake tools on PATH; never runs UI tests, signs, or notarizes.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="$(mktemp -d -t qe-build-sh-test)"
trap 'rm -rf "$WORK"' EXIT
fails=0
pass() { echo "PASS: $*"; }
fail() { echo "FAIL: $*"; fails=$((fails + 1)); }

# 1. A locked screen is read as locked even when the ioreg pipeline gets
#    SIGPIPE (grep -q stops reading early and pipefail sees the failure).
mkdir -p "$WORK/locked-bin"
cat >"$WORK/locked-bin/ioreg" <<'FAKE'
#!/bin/bash
# The lock key many times: grep -A1 then writes far more than one pipe
# buffer, and gets SIGPIPE once grep -q has seen the first match and quit.
for i in $(seq 1 20000); do
    printf '\t\t\t<key>CGSSessionScreenIsLocked</key>\n\t\t\t<true/>\n'
done
FAKE
chmod +x "$WORK/locked-bin/ioreg"
out="$(PATH="$WORK/locked-bin:$PATH" "$ROOT/build.sh" uicheck 2>&1)"; status=$?
if [ "$status" -ne 0 ] && grep -q "The screen is locked" <<<"$out"; then
    pass "locked screen with SIGPIPE in the pipeline is reported as locked"
else
    fail "locked screen misread (exit $status): $(tail -2 <<<"$out")"
fi

# 2. dist --skip-tests repeats its warning as the LAST output, even when the
#    packaging fails early (fake xcodegen fails at once).
mkdir -p "$WORK/fail-bin"
printf '#!/bin/bash\necho "fake xcodegen failure" >&2\nexit 1\n' >"$WORK/fail-bin/xcodegen"
chmod +x "$WORK/fail-bin/xcodegen"
out="$(PATH="$WORK/fail-bin:$PATH" "$ROOT/build.sh" dist M99 --skip-tests 2>&1)"; status=$?
last="$(tail -1 <<<"$out")"
if [ "$status" -ne 0 ] && [[ "$last" == WARNING:*skip-tests* ]]; then
    pass "dist --skip-tests ends with its warning"
else
    fail "dist --skip-tests last line is: $last (exit $status)"
fi
[ ! -e "$ROOT/builds/QuickEdit-M99.zip" ] || fail "a zip was made"
[ ! -e "$ROOT/builds/QuickEdit-M99.dmg" ] || fail "a DMG was made"

# 3. `unit` and `test` run the shell tests (M2 review row 7) and fail when one
#    fails, before any Xcode work. QE_SHELL_TESTS_DIR points them at a folder
#    with one failing test; a fake xcodebuild records whether Xcode ran.
mkdir -p "$WORK/shell-fail" "$WORK/xc-bin"
printf '#!/bin/bash\necho "deliberate failure"\nexit 3\n' >"$WORK/shell-fail/always-fails.sh"
chmod +x "$WORK/shell-fail/always-fails.sh"
printf '#!/bin/bash\ntouch "%s/xcodebuild-ran"\nexit 1\n' "$WORK" >"$WORK/xc-bin/xcodebuild"
chmod +x "$WORK/xc-bin/xcodebuild"
for cmd in unit test; do
    rm -f "$WORK/xcodebuild-ran"
    out="$(QE_SHELL_TESTS_DIR="$WORK/shell-fail" PATH="$WORK/xc-bin:$PATH" "$ROOT/build.sh" "$cmd" 2>&1)"; status=$?
    if [ "$status" -ne 0 ] && grep -q "always-fails.sh" <<<"$out" && grep -q "SHELL TESTS: FAILED" <<<"$out" \
        && [ ! -e "$WORK/xcodebuild-ran" ]; then
        pass "./build.sh $cmd runs the shell tests and stops on a failure"
    else
        fail "./build.sh $cmd with a failing shell test (exit $status, xcodebuild ran: $([ -e "$WORK/xcodebuild-ran" ] && echo yes || echo no)): $(tail -2 <<<"$out")"
    fi
done

# 4. `speed` (M3+M5 review row 7) runs the three speed tests in an optimized
#    Debug build with its own derived data, removed afterwards, and fails
#    when xcodebuild fails. Fake xcodegen and xcodebuild record what ran.
mkdir -p "$WORK/speed-bin"
printf '#!/bin/bash\nexit 0\n' >"$WORK/speed-bin/xcodegen"
# The run makes the Debug app's container first when this Mac has none
# (build.sh ensure_debug_container): the fake "build" makes an app whose
# start makes the stand-in container, as macOS does at a first launch.
# The stand-in (QE_TEST_DEBUG_CONTAINER) is used both ways: present, and
# missing (sandbox review B: the speed check failed on a Mac with no
# container, because the fake failed the extra build).
cat >"$WORK/speed-bin/xcodebuild" <<FAKE
#!/bin/bash
if [ "\${@: -1}" = build ]; then
    echo build >>"$WORK/speed-calls"
    prev=""
    for a in "\$@"; do
        if [ "\$prev" = "-derivedDataPath" ]; then
            app="\$a/Build/Products/Debug/QuickEdit.app/Contents/MacOS"
            mkdir -p "\$app"
            printf '#!/bin/bash\nmkdir -p "%s/tmp"\nsleep 5\n' "\$QE_TEST_DEBUG_CONTAINER" >"\$app/QuickEdit"
            chmod +x "\$app/QuickEdit"
        fi
        prev="\$a"
    done
    exit 0
fi
echo test >>"$WORK/speed-calls"
printf '%s\n' "\$@" >"$WORK/speed-args"
printf '%s' "\${TEST_RUNNER_QE_BIG_FILE_TESTS:-}" >"$WORK/speed-big-files"
prev=""
for a in "\$@"; do
    if [ "\$prev" = "-derivedDataPath" ]; then mkdir -p "\$a"; echo "\$a" >"$WORK/speed-derived"; fi
    prev="\$a"
done
exit 1
FAKE
chmod +x "$WORK/speed-bin/xcodegen" "$WORK/speed-bin/xcodebuild"
for container in present missing; do
missing=""
rm -rf "$WORK/container" "$WORK/speed-args" "$WORK/speed-derived" "$WORK/speed-calls" "$WORK/speed-big-files"
[ "$container" = present ] && mkdir -p "$WORK/container/tmp"
out="$(QE_TEST_DEBUG_CONTAINER="$WORK/container" PATH="$WORK/speed-bin:$PATH" "$ROOT/build.sh" speed 2>&1)"; status=$?
calls="$(tr '\n' ' ' <"$WORK/speed-calls" 2>/dev/null)"
want_calls="test "
[ "$container" = missing ] && want_calls="build test "
[ "$calls" = "$want_calls" ] || missing+=" calls '$calls' (want '$want_calls')"
args="$(cat "$WORK/speed-args" 2>/dev/null)"
derived="$(cat "$WORK/speed-derived" 2>/dev/null)"
for want in "-configuration" "Debug" "SWIFT_OPTIMIZATION_LEVEL=-O" "SWIFT_COMPILATION_MODE=wholemodule" \
    "CODE_SIGN_IDENTITY=-" "ENABLE_HARDENED_RUNTIME=NO" \
    "-only-testing:QuickEditTests/LinePanelTests/testSelectLineOneMillionIn100MB" \
    "-only-testing:QuickEditTests/LinePanelTests/testSelectLineBackNearlyOneMillionIn100MB" \
    "-only-testing:QuickEditTests/PageModeTests/testTenMegabyteSwitchTime" \
    "-only-testing:QuickEditTests/WrapToPageStallTests/testTenMegabyteNoStallAfterSwitch" \
    "-only-testing:QuickEditTests/PrintTests/testTenMegabyteExportKeepsTheWindowResponsive" \
    "-only-testing:QuickEditTests/PrintTests/testTenMegabyteExportInWrapToPageKeepsTheWindowResponsive" \
    "-only-testing:QuickEditTests/PrintTests/testTenMegabyteExportInWrapToPageStaysUnderTwiceTheText" \
    "-only-testing:QuickEditTests/PlainTextIOTests/testLineEndingCountOf100MBIsFast" \
    "-only-testing:QuickEditTests/TypingSpeedTests/testWrapToPageTypingAtTheStartOf100MB" \
    "-only-testing:QuickEditTests/TypingSpeedTests/testTypingAtTheEndOf10MBDefaultView" \
    "-only-testing:QuickEditTests/TypingSpeedTests/testReturnNearTheStartOf49MBIndexed" \
    "-only-testing:QuickEditTests/TypingSpeedTests/testPasting10MBIntoAnEmptyDocument" \
    "-only-testing:QuickEditTests/LargeFileSpeedTests/testOneGigabyteOpensReadOnlyWithinTheLimits" \
    "-only-testing:QuickEditTests/LargeFileSpeedTests/testHalfGigabyteOpensEditableWithinTheLimits" \
    "-only-testing:QuickEditTests/LargeFileSpeedTests/testOneGigabyteReloadStaysWithinTheLimits"; do
    grep -qxF -- "$want" <<<"$args" || missing+=" $want"
done
# The big-file tests run only with their switch on (M8, vote V3).
[ "$(cat "$WORK/speed-big-files" 2>/dev/null)" = "1" ] || missing+=" TEST_RUNNER_QE_BIG_FILE_TESTS=1"
if [ "$status" -ne 0 ] && [ -z "$missing" ] && [ -n "$derived" ] && [ "$derived" != "$ROOT/build/DerivedData" ] \
    && [ ! -e "$derived" ]; then
    pass "./build.sh speed (container $container) runs the speed tests optimized in its own derived data and removes it"
else
    fail "./build.sh speed, container $container (exit $status, missing args:${missing:-none}, derived: ${derived:-none}, left behind: $([ -n "$derived" ] && [ -e "$derived" ] && echo yes || echo no)): $(tail -2 <<<"$out")"
fi
done

# 5. `uicheck` (M6 review row 11): any error inside the check means NOT
#    possible and a non-zero exit. (a) TMPDIR cannot be written, so bash
#    cannot make temp files (here-strings use them); the screen is locked.
#    (b) automationmodetool fails and prints nothing; the screen is unlocked.
mkdir -p "$WORK/lock-small-bin" "$WORK/amt-fail-bin"
printf '#!/bin/bash\nprintf "\\t<key>CGSSessionScreenIsLocked</key>\\n\\t<true/>\\n"\n' >"$WORK/lock-small-bin/ioreg"
printf '#!/bin/bash\nprintf "\\t<key>CGSSessionOnConsoleKey</key>\\n\\t<true/>\\n"\n' >"$WORK/amt-fail-bin/ioreg"
printf '#!/bin/bash\nexit 1\n' >"$WORK/amt-fail-bin/automationmodetool"
chmod +x "$WORK/lock-small-bin/ioreg" "$WORK/amt-fail-bin/ioreg" "$WORK/amt-fail-bin/automationmodetool"
out="$(TMPDIR="$WORK/no-such-tmp" PATH="$WORK/lock-small-bin:$PATH" "$ROOT/build.sh" uicheck 2>&1)"; status=$?
if [ "$status" -ne 0 ] && grep -q "NOT" <<<"$out"; then
    pass "uicheck with an unwritable TMPDIR reports NOT possible"
else
    fail "uicheck with an unwritable TMPDIR (exit $status): $(tail -2 <<<"$out")"
fi
out="$(PATH="$WORK/amt-fail-bin:$PATH" "$ROOT/build.sh" uicheck 2>&1)"; status=$?
if [ "$status" -ne 0 ] && grep -q "NOT" <<<"$out"; then
    pass "uicheck with a failing automationmodetool reports NOT possible"
else
    fail "uicheck with a failing automationmodetool (exit $status): $(tail -2 <<<"$out")"
fi

# 6. `appstore` (1.3.0): the archive is always made; the check and the export
#    run only with the store identities and the provisioning profile. Fake
#    security, xcodebuild and xcodegen on PATH, and a fake xcrun that must
#    never run (no notarizing). HOME holds the stand-in profile folder.
mkdir -p "$WORK/appstore-bin" "$WORK/appstore-home/Library/MobileDevice/Provisioning Profiles"
printf '#!/bin/bash\nexit 0\n' >"$WORK/appstore-bin/xcodegen"
cat >"$WORK/appstore-bin/xcrun" <<'FAKE'
#!/bin/bash
echo "xcrun $*" >>"$QE_FAKE_CALLS"
exit 1
FAKE
cat >"$WORK/appstore-bin/security" <<'FAKE'
#!/bin/bash
echo "security $*" >>"$QE_FAKE_CALLS"
case "$1" in
    find-identity)
        echo '  1) 1111 "Developer ID Application: Yi Li (8Q5V8XK85Y)"'
        if [ "${QE_FAKE_DIST:-0}" = 1 ]; then echo '  2) 2222 "Apple Distribution: Yi Li (8Q5V8XK85Y)"'; fi
        if [ "${QE_FAKE_INSTALLER:-0}" = 1 ] && [[ " $* " != *" -p codesigning "* ]]; then
            echo '  3) 3333 "3rd Party Mac Developer Installer: Yi Li (8Q5V8XK85Y)"'
        fi
        echo "     N valid identities found" ;;
    cms)
        printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>Name</key><string>%s</string></dict></plist>\n' "$QE_FAKE_PROFILE_NAME" ;;
    *) echo "fake security: unexpected: $*" >&2; exit 2 ;;
esac
FAKE
cat >"$WORK/appstore-bin/xcodebuild" <<'FAKE'
#!/bin/bash
echo "xcodebuild $*" >>"$QE_FAKE_CALLS"
prev=""; archive=""; export_path=""; export_mode=0
for a in "$@"; do
    case "$prev" in
        -archivePath) archive="$a" ;;
        -exportPath) export_path="$a" ;;
    esac
    [ "$a" = -exportArchive ] && export_mode=1
    prev="$a"
done
if [ "$export_mode" = 1 ]; then
    mkdir -p "$export_path" && echo "fake pkg" >"$export_path/QuickEdit.pkg"
    exit 0
fi
mkdir -p "$archive/Products/Applications" && cp -R "$QE_FAKE_APP" "$archive/Products/Applications/QuickEdit.app"
FAKE
chmod +x "$WORK/appstore-bin"/*

# A fake QuickEdit.app that passes scripts/appstore-check.sh (version 1.3.0),
# or with another version when a second argument says so.
make_store_app() { # make_store_app DIR [VERSION]
    local app="$1/QuickEdit.app"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
    cp /usr/bin/true "$app/Contents/MacOS/QuickEdit"
    cat >"$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>QuickEdit</string>
<key>CFBundleShortVersionString</key><string>${2:-$store_version}</string>
<key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
<key>ITSAppUsesNonExemptEncryption</key><false/>
</dict></plist>
PLIST
    cat >"$app/Contents/Resources/PrivacyInfo.xcprivacy" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>NSPrivacyTracking</key><false/></dict></plist>
PLIST
    printf 'placeholder\n' >"$app/Contents/Resources/Assets.car"
    cat >"$1/ent.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>com.apple.security.app-sandbox</key><true/>
<key>com.apple.security.files.user-selected.read-write</key><true/>
</dict></plist>
PLIST
    codesign --force --sign - --entitlements "$1/ent.plist" "$app" >/dev/null 2>&1 \
        || { echo "fixture codesign failed" >&2; exit 1; }
}
version="$(sed -n 's/.*MARKETING_VERSION: *"\([^"]*\)".*/\1/p' "$ROOT/project.yml" | head -1)"
store_version="$version"
mkdir -p "$WORK/store-good" "$WORK/store-old"
make_store_app "$WORK/store-good"
make_store_app "$WORK/store-old" 9.9.9
touch "$WORK/appstore-home/Library/MobileDevice/Provisioning Profiles/qe.provisionprofile"

# run_appstore DIR: runs `build.sh appstore` with the fakes, into DIR. Sets out and status.
run_appstore() {
    rm -rf "$1"; mkdir -p "$1"
    out="$(HOME="$WORK/appstore-home" PATH="$WORK/appstore-bin:$PATH" QE_FAKE_CALLS="$1/calls" \
        QE_TEST_APPSTORE_DIR="$1/archive-out" QE_TEST_PKG_DIR="$1/pkgs" \
        "$ROOT/build.sh" appstore 2>&1)"; status=$?
}

# A. No store identities: the archive is made unsigned-for-store, the output
#    names both identities, exit 2, and nothing is checked or exported.
QE_FAKE_APP="$WORK/store-good/QuickEdit.app" run_appstore "$WORK/as-a"
if [ "$status" -eq 2 ] && grep -q '"Apple Distribution"' <<<"$out" \
    && grep -q '3rd Party Mac Developer Installer' <<<"$out" \
    && grep -q 'archive OK, store signing skipped:' <<<"$out" \
    && grep -Eq 'CURRENT_PROJECT_VERSION=[0-9]{12}( |$)' "$WORK/as-a/calls" \
    && [ -d "$WORK/as-a/archive-out/QuickEdit.xcarchive/Products/Applications/QuickEdit.app" ] \
    && grep -qF 'OTHER_SWIFT_FLAGS=$(inherited) -D APPSTORE' "$WORK/as-a/calls" \
    && grep -q 'CODE_SIGN_IDENTITY=-' "$WORK/as-a/calls" \
    && ! grep -q -- '-exportArchive' "$WORK/as-a/calls" && [ ! -e "$WORK/as-a/pkgs" ]; then
    pass "./build.sh appstore without identities: archive only, names the identities, exit 2"
else
    fail "./build.sh appstore without identities (exit $status): $(tail -3 <<<"$out")"
fi

# B. Both identities but no provisioning profile: exit 2 names the profile,
#    the archive is still made, and nothing is exported.
QE_FAKE_DIST=1 QE_FAKE_INSTALLER=1 QE_FAKE_PROFILE_NAME=Other QE_FAKE_APP="$WORK/store-good/QuickEdit.app" \
    run_appstore "$WORK/as-b"
if [ "$status" -eq 2 ] && grep -q 'QuickEdit Mac App Store' <<<"$out" && grep -q 'provisioning profile' <<<"$out" \
    && [ -d "$WORK/as-b/archive-out/QuickEdit.xcarchive" ] && ! grep -q -- '-exportArchive' "$WORK/as-b/calls"; then
    pass "./build.sh appstore without the profile names it, exit 2, no export"
else
    fail "./build.sh appstore without the profile (exit $status): $(tail -3 <<<"$out")"
fi

# C. Identities and profile, but the app fails scripts/appstore-check.sh
#    (version 9.9.9): exit 1, the archive is made, and nothing is exported.
QE_FAKE_DIST=1 QE_FAKE_INSTALLER=1 QE_FAKE_PROFILE_NAME="QuickEdit Mac App Store" QE_FAKE_APP="$WORK/store-old/QuickEdit.app" \
    run_appstore "$WORK/as-c"
if [ "$status" -eq 1 ] && grep -q 'FAIL: CFBundleShortVersionString' <<<"$out" \
    && grep -qF 'CODE_SIGN_IDENTITY=-' "$WORK/as-c/calls" \
    && ! grep -q -- '-exportArchive' "$WORK/as-c/calls" && [ ! -e "$WORK/as-c/pkgs" ]; then
    pass "./build.sh appstore does not export an app that fails the check"
else
    fail "./build.sh appstore with a failing app (exit $status): $(tail -3 <<<"$out")"
fi

# D. Everything present and a good app: the pkg is exported with the profile
#    from QE_APPSTORE_PROFILE, nothing is notarized, and the pkg name has the
#    version from project.yml.
QE_FAKE_DIST=1 QE_FAKE_INSTALLER=1 QE_FAKE_PROFILE_NAME="Test Profile" QE_APPSTORE_PROFILE="Test Profile" \
    QE_FAKE_APP="$WORK/store-good/QuickEdit.app" run_appstore "$WORK/as-d"
plist="$WORK/as-d/archive-out/ExportOptions.plist"
pb() { /usr/libexec/PlistBuddy -c "Print :$1" "$plist" 2>/dev/null; }
if [ "$status" -eq 0 ] && [ -s "$WORK/as-d/pkgs/QuickEdit-$version-appstore.pkg" ] \
    && grep -q -- '-exportArchive' "$WORK/as-d/calls" && ! grep -q '^xcrun' "$WORK/as-d/calls" \
    && grep -Eq 'CURRENT_PROJECT_VERSION=[0-9]{12}( |$)' "$WORK/as-d/calls" \
    && [ "$(pb method)" = app-store-connect ] && [ "$(pb destination)" = export ] \
    && [ "$(pb signingStyle)" = manual ] && [ "$(pb teamID)" = 8Q5V8XK85Y ] \
    && [ "$(pb signingCertificate)" = "Apple Distribution" ] \
    && [ "$(pb installerSigningCertificate)" = "3rd Party Mac Developer Installer" ] \
    && [ "$(pb provisioningProfiles:dev.yili.QuickEdit)" = "Test Profile" ]; then
    pass "./build.sh appstore exports builds/QuickEdit-$version-appstore.pkg with the store export options, no notarizing"
else
    fail "./build.sh appstore export (exit $status, plist: $(pb method)/$(pb provisioningProfiles:dev.yili.QuickEdit)): $(tail -3 <<<"$out")"
fi

echo "build-sh-test: $fails failure(s)"
[ "$fails" -eq 0 ]
