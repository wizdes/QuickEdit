#!/bin/bash
# QuickEdit's one entry point (Doc B section 4).
#   ./build.sh                        Release build to build/Release/QuickEdit.app, signed
#   ./build.sh test                   shell tests (bench/tests/*.sh), Debug build + unit and UI tests
#   ./build.sh unit                   shell tests, then unit tests only (works with the screen locked)
#   ./build.sh only <T[/C[/m]]>...    just these tests, same checks (for reruns)
#   ./build.sh speed                  the speed tests in an optimized build with their real
#                                     limits (Select Line 200 ms both ways, Wrap to Page 300 ms,
#                                     no main-thread block over 100 ms after it or during a 10 MB
#                                     PDF export, export memory under 2x the text (Wrap to Page: pages laid out first), line-ending
#                                     count of 100 MB 100 ms, Wrap to Page typing p95 8 ms; 1.2.0: typing
#                                     with the gutter and map p95 8 ms, Return in 49 MB p95 8 ms, 10 MB
#                                     paste 200 ms; 1 GB opens
#                                     read-only and 512 MB editable, each with no main-thread block
#                                     over 200 ms and a peak under 1.5 GB, and a 1 GB reload within the
#                                     same limits: needs about 2 GB free disk)
#   ./build.sh dist <name> [--skip-tests]
#                                     full tests, then Release build, DMG to builds/QuickEdit-<name>.dmg
#                                     (scripts/make-dmg.sh: the app and the DMG notarized and stapled
#                                     when the keychain is open; never a zip)
#   ./build.sh appstore               Mac App Store package builds/QuickEdit-<version>-appstore.pkg:
#                                     archive at build/appstore/QuickEdit.xcarchive (OTHER_SWIFT_FLAGS
#                                     -D APPSTORE, never notarized), then scripts/appstore-check.sh must
#                                     pass, then -exportArchive with scripts/ExportOptions-appstore.plist.
#                                     Needs the "Apple Distribution" and "3rd Party Mac Developer
#                                     Installer" (or "Mac Installer Distribution") identities and the
#                                     profile named by QE_APPSTORE_PROFILE (default "QuickEdit Mac App
#                                     Store"). Without them: "archive OK, store signing skipped: ...", exit 2.
# Every command prints its result and exits non-zero on failure.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"
BUILD="$ROOT/build"
DERIVED="$BUILD/DerivedData"
PROJECT="$ROOT/QuickEdit.xcodeproj"
APP="$BUILD/Release/QuickEdit.app"
ENTITLEMENTS="$ROOT/QuickEdit/Resources/QuickEdit.entitlements"
DEVID="Developer ID Application: Yi Li (8Q5V8XK85Y)"
NOTARY_PROFILE="fastpad-notary"
BUILD_NUMBER="$(git -C "$ROOT" rev-list --count HEAD 2>/dev/null || echo 1)"
APPSTORE_PROFILE="${QE_APPSTORE_PROFILE:-QuickEdit Mac App Store}"
# bench/tests/build-sh-test.sh only: stand-in folders, so its fake xcodebuild
# never writes into this checkout's build/ or builds/.
APPSTORE_DIR="${QE_TEST_APPSTORE_DIR:-$BUILD/appstore}"
PKG_DIR="${QE_TEST_PKG_DIR:-$ROOT/builds}"

die() { echo "FAILED: $*" >&2; exit 1; }

generate() {
    xcodegen generate --spec "$ROOT/project.yml" --project "$ROOT" --quiet \
        || die "xcodegen generate"
    echo "xcodegen: Created project $PROJECT"
}

# True when Developer ID signing works right now. A locked login keychain
# makes codesign fail with errSecInternalComponent, so try it on a scratch file.
keychain_open() {
    local probe
    probe="$(mktemp -t qe-sign-probe)"
    cp /usr/bin/true "$probe"
    if perl -e 'alarm 30; exec @ARGV' codesign --force --sign "$DEVID" "$probe" </dev/null >/dev/null 2>&1; then
        rm -f "$probe"; return 0
    fi
    rm -f "$probe"; return 1
}

release_build() {
    generate
    local log="$BUILD/release-build.log"
    mkdir -p "$BUILD"
    echo "xcodebuild: Release (log: $log)"
    if ! xcodebuild -project "$PROJECT" -scheme QuickEdit -configuration Release \
        -derivedDataPath "$DERIVED" CODE_SIGN_IDENTITY=- CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
        build >"$log" 2>&1; then
        grep -E ': error: |BUILD FAILED' "$log" | head -20 >&2
        die "Release build (log: $log)"
    fi
    rm -rf "$APP"
    mkdir -p "$BUILD/Release"
    ditto "$DERIVED/Build/Products/Release/QuickEdit.app" "$APP"
    [ -x "$APP/Contents/MacOS/QuickEdit" ] || die "$APP/Contents/MacOS/QuickEdit missing"

    if keychain_open; then
        codesign --force --options runtime --timestamp --entitlements "$ENTITLEMENTS" --sign "$DEVID" "$APP" \
            || die "Developer ID signing"
        echo "SIGNING: $DEVID"
        SIGNED_DEVID=1
    else
        codesign --force --options runtime --entitlements "$ENTITLEMENTS" --sign - "$APP" \
            || die "ad-hoc signing"
        echo "SIGNING: ad-hoc (keychain locked)"
        SIGNED_DEVID=0
    fi
    codesign --verify --strict "$APP" || die "codesign --verify"
    echo "built: $APP (version $(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist") build $BUILD_NUMBER)"
}

# XCUITest must turn on macOS Automation Mode. When the Mac needs a password
# for that and nobody types it, the runner times out AND leaves testmanagerd
# stuck, so every later test run hangs. Check first instead.
# True when the login screen is locked. IOConsoleLocked can say No while the
# screen is locked; CGSSessionScreenIsLocked is reliable. The ioreg output is
# read into a variable first: in a pipeline, `grep -q` quits at its first
# match, an earlier stage can then die of SIGPIPE, and pipefail turns a
# locked screen into "not locked".
# The match is done in bash itself (no here-string, so no temp file).
screen_locked() {
    local reg
    reg="$(ioreg -n Root -d1 -a)" || die "ioreg failed; cannot tell whether the screen is locked (UI tests NOT possible)"
    [[ "$reg" =~ CGSSessionScreenIsLocked\</key\>[[:space:]]*\<true/\> ]]
}

ui_tests_possible() {
    if screen_locked; then
        echo "UI TESTS: NOT RUN. The screen is locked; unlock it and run again." >&2
        return 1
    fi
    # Any error in this check means NOT possible (M6 review row 11): the
    # tool must run, exit 0 and say something.
    local status amt=0
    status="$(perl -e 'alarm 20; exec @ARGV' automationmodetool </dev/null 2>&1)" || amt=$?
    if [ "$amt" -ne 0 ] || [ -z "$status" ]; then
        echo "UI TESTS: NOT RUN. automationmodetool failed (exit $amt); cannot tell whether Automation Mode can turn on." >&2
        [ -z "$status" ] || echo "  $status" >&2
        return 1
    fi
    if [[ "$status" == *"Automation Mode is disabled"* && "$status" == *"requires user authentication"* ]]; then
        echo "UI TESTS: NOT RUN. Automation Mode is off and needs a password to turn on." >&2
        echo "  To allow UI tests on this Mac, run once in a terminal:" >&2
        echo "  sudo automationmodetool enable-automationmode-without-authentication" >&2
        return 1
    fi
    return 0
}

# The Debug app is sandboxed (M9) under its own bundle ID (project.yml), so
# it may read and write only its own container and files the user picks.
# The UI test fixtures and the unit tests' screenshots live in that
# container's tmp folder. Never the real app's container.
DEBUG_BUNDLE_ID="dev.yili.QuickEdit.debug"
DEBUG_CONTAINER="$HOME/Library/Containers/$DEBUG_BUNDLE_ID/Data"
# bench/tests/build-sh-test.sh only: a stand-in container folder, so its
# fake xcodebuild runs work whether or not this Mac has the real one.
if [ -n "${QE_TEST_DEBUG_CONTAINER:-}" ]; then
    case "$QE_TEST_DEBUG_CONTAINER" in
        */Library/Containers/*) echo "QE_TEST_DEBUG_CONTAINER must not be a real container: $QE_TEST_DEBUG_CONTAINER" >&2; exit 1 ;;
    esac
    DEBUG_CONTAINER="$QE_TEST_DEBUG_CONTAINER"
fi

# macOS makes an app's container at its first launch. A fresh Mac has none,
# so build the Debug app and start it once, then stop it.
ensure_debug_container() {
    [ -d "$DEBUG_CONTAINER/tmp" ] && return 0
    local log="$BUILD/debug-container.log" app="$TEST_DERIVED/Build/Products/Debug/QuickEdit.app"
    echo "making the Debug app's container (first sandboxed run on this Mac; log: $log)"
    xcodebuild -project "$PROJECT" -scheme QuickEdit -configuration Debug -derivedDataPath "$TEST_DERIVED" \
        -destination 'platform=macOS,arch=arm64' CODE_SIGN_IDENTITY=- CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
        ${TEST_SETTINGS[@]+"${TEST_SETTINGS[@]}"} build >"$log" 2>&1 || die "Debug build for the container (log: $log)"
    "$app/Contents/MacOS/QuickEdit" -ApplePersistenceIgnoreState YES -NSQuitAlwaysKeepsWindows NO >>"$log" 2>&1 &
    local pid=$! i
    for i in $(seq 1 100); do [ -d "$DEBUG_CONTAINER/tmp" ] && break; sleep 0.1; done
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    [ -d "$DEBUG_CONTAINER/tmp" ] || die "the Debug app made no container at $DEBUG_CONTAINER"
}

# Files and folders the UI tests read and save into (see QuickEditUITests/UITestSupport.swift).
# Each run gets a new folder, so nothing is deleted here.
make_fixtures() {
    local dir="$1"
    [ ! -e "$dir" ] || die "fixture folder $dir already exists"
    mkdir -p "$dir"
    local name
    for name in open-type-save new-save boundary ext-on ext-off ext-md ext-replace open-panel shots \
        transient external-clean external-edited locked close-named close-untitled \
        rename-move rename-move/dest restore recent cascade revert encodings dark-mode sandbox-restore gutter-map; do
        mkdir -p "$dir/$name"
    done
    printf 'abc\n' >"$dir/open-type-save/hello.txt"
    printf 'start\n' >"$dir/boundary/boundary.txt"
    printf 'opened by the Open panel\n' >"$dir/open-panel/openme.txt"
    # M9: saving "plain" with the .txt box on asks before replacing this
    # (QuickEditUITests/SandboxUITests.swift).
    printf 'keep me\n' >"$dir/ext-replace/plain.txt"
    # M9: the first window of the outside-file restoration test. With saved
    # state read, an app that last quit with no windows opens none, so the
    # test opens this one at launch (QuickEditUITests/SandboxUITests.swift).
    printf 'first window\n' >"$dir/sandbox-restore/start.txt"
    # M2 document life (QuickEditUITests/DocumentLifeTests.swift and friends).
    printf 'replaces the untitled window\n' >"$dir/transient/replace.txt"
    printf 'before\n' >"$dir/external-clean/outside.txt"
    printf 'before\n' >"$dir/external-edited/outside.txt"
    printf 'locked text\n' >"$dir/locked/locked.txt"
    chflags uchg "$dir/locked/locked.txt"
    printf 'named\n' >"$dir/close-named/named.txt"
    printf 'move me\n' >"$dir/rename-move/original.txt"
    printf 'recent\n' >"$dir/recent/recent.txt"
    printf 'saved text\n' >"$dir/revert/revert.txt"
    # M3 encodings (QuickEditUITests/EncodingPanelTests.swift).
    printf 'caf\303\251\n' >"$dir/encodings/utf8.txt"
    printf 'caf\351\n' >"$dir/encodings/latin.txt"
    xattr -w com.apple.TextEncoding 'windows-1252;1280' "$dir/encodings/latin.txt"
    printf 'one\r\ntwo\r\n' >"$dir/encodings/crlf.txt"
    # M3+M5 review row 9 (QuickEditUITests/M35ReviewUITests.swift).
    printf 'abc\n' >"$dir/encodings/cancel.txt"
    # The dark mode test opens this instead of typing 540 characters
    # (QuickEditUITests/LayoutTests.swift, testDarkModeKeepsTextReadable).
    awk 'BEGIN { for (i = 0; i < 20; i++) printf "readable text in dark mode\n" }' >"$dir/dark-mode/dark.txt"
    # 1.2.0: about 60 lines of code-like text for the gutter and map
    # screenshot (QuickEditUITests/SublimeFeaturesUITests.swift).
    awk 'BEGIN { for (i = 1; i <= 60; i++) { if (i % 10 == 1) printf "func step%d() {\n", i; else if (i % 10 == 0) printf "}\n"; else printf "    let value%d = compute(%d) // line %d\n", i, i * 7, i } }' \
        >"$dir/gutter-map/sixty.txt"
    # About 1 MB of numbered lines; the restoration test selects line 13000.
    awk 'BEGIN { for (i = 0; i < 26000; i++) printf "line %d of the restoration fixture\n", i }' \
        >"$dir/restore/restore-1mb.txt"
}

# True when the test list $1 can run a UI test that opens the large outside
# file: the full run (empty list), the whole UI target or SandboxUITests
# class, or one of its large-file tests.
needs_big_outside_file() {
    local only="$1" target
    [ -z "$only" ] && return 0
    for target in $only; do
        case "$target" in
            QuickEditUITests|QuickEditUITests/SandboxUITests|QuickEditUITests/SandboxUITests/testLargeOutsideFile*) return 0 ;;
        esac
    done
    return 1
}

# Fixture and outside folders left by runs that ended over 2 hours ago (no
# run lasts that long: QE_TEST_TIMEOUT is at most 40 minutes). Newer ones may belong
# to a run in another clone, which shares the Debug app's container.
remove_old_fixtures() {
    local dir
    for dir in "$DEBUG_CONTAINER/tmp/QuickEditUITestFixtures" "$BUILD/uitest-outside"; do
        [ -d "$dir" ] || continue
        find "$dir" -mindepth 1 -maxdepth 1 -type d -mmin +120 -print0 | while IFS= read -r -d '' old; do
            chflags -R nouchg "$old" 2>/dev/null || true
            rm -rf "$old" || echo "NOTE: could not remove the old fixture folder $old" >&2
        done
    done
}

# Locked fixtures (chflags uchg) cannot be deleted; unlock them after a run.
unlock_fixtures() {
    chflags -R nouchg "$1" 2>/dev/null || true
}

# Where run_tests builds, extra build settings, and its last log. `speed`
# changes the first two.
TEST_DERIVED="$DERIVED"
TEST_SETTINGS=()
TEST_LOG=""

# Runs xcodebuild test and checks the result bundle: zero tests, any skipped
# test, any failure, or any retried test is a failure.
run_tests() {
    local only="$1" label="$2"
    generate
    local stamp results log
    stamp="$(date +%Y%m%d-%H%M%S)"
    results="$BUILD/test-results/$label-$stamp.xcresult"
    log="$BUILD/test-results/$label-$stamp.log"
    mkdir -p "$BUILD/test-results"
    TEST_LOG="$log"
    local args=(-project "$PROJECT" -scheme QuickEdit -configuration Debug -derivedDataPath "$TEST_DERIVED"
        -resultBundlePath "$results" -destination 'platform=macOS,arch=arm64'
        CODE_SIGN_IDENTITY=- CURRENT_PROJECT_VERSION="$BUILD_NUMBER" ${TEST_SETTINGS[@]+"${TEST_SETTINGS[@]}"}
        )
    if [ -n "$only" ]; then
        for target in $only; do args+=("-only-testing:$target"); done
    fi
    # The UI test runner is sandboxed: it can read any path but write only
    # inside its own container. So the fixture files are made here, inside
    # the sandboxed Debug app's container, where the app may read and write.
    ensure_debug_container
    remove_old_fixtures
    local fixtures="$DEBUG_CONTAINER/tmp/QuickEditUITestFixtures/$label-$stamp"
    make_fixtures "$fixtures"
    export TEST_RUNNER_QE_FIXTURES="$fixtures"
    # One file OUTSIDE the container, which the app may use only once it is
    # picked in the Open panel (QuickEditUITests/SandboxUITests.swift).
    local outside="$BUILD/uitest-outside/$label-$stamp"
    mkdir -p "$outside"
    printf 'outside\n' >"$outside/user.txt"
    printf 'restored from outside\n' >"$outside/restore.txt"
    printf 'life\n' >"$outside/life.txt"
    printf 'caf\303\251\n' >"$outside/latin.txt"
    printf 'before\n' >"$outside/reload.txt"
    printf 'pdf source\n' >"$outside/pdf-source.txt"
    printf 'not a pdf yet\n' >"$outside/existing.pdf"
    printf 'extension\n' >"$outside/ext.txt"
    printf 'v1\n' >"$outside/versions.txt"
    printf 'old target\n' >"$outside/big-target.txt"
    # Over the 50 MB large-file limit, so QuickEdit clones it (M8 V3). 55 MB,
    # so only for runs that include a large-file UI test (sandbox review H).
    if needs_big_outside_file "$only"; then
        awk 'BEGIN { for (i = 0; i < 1400000; i++) printf "line %07d of the large outside file\n", i }' >"$outside/big.txt"
    fi
    export TEST_RUNNER_QE_OUTSIDE="$outside"
    # Screenshots the unit tests draw (read by root): written in the
    # container, copied to build/shots after the run.
    local shots="$DEBUG_CONTAINER/tmp/QuickEditShots/$label-$stamp"
    mkdir -p "$shots"
    export TEST_RUNNER_QE_SHOTS="$shots"
    echo "xcodebuild test: $label (log: $log)"
    echo "fixtures: $fixtures"
    echo "results: $results"
    local status=0
    # A hung test host must not hang the build: xcodebuild gets a hard limit.
    perl -e 'alarm shift; exec @ARGV' "${QE_TEST_TIMEOUT:-1200}" xcodebuild test "${args[@]}" \
        </dev/null >"$log" 2>&1 || status=$?
    if [ "$status" -eq 142 ]; then
        echo "xcodebuild test hit the ${QE_TEST_TIMEOUT:-1200} s limit and was stopped" >&2
    fi
    unlock_fixtures "$fixtures"
    # The large outside file and its copies take about 55 MB each per run;
    # a copy saved with no extension is "big-copy".
    rm -f "$outside/big.txt" "$outside/big-copy.txt" "$outside/big-copy" "$outside/big-target.txt"
    if [ -n "$(ls -A "$shots")" ]; then
        mkdir -p "$BUILD/shots"
        ditto "$shots" "$BUILD/shots"
        echo "shots: copied to $BUILD/shots"
    fi
    # Stop any test host or UI-test app copy the run left behind.
    pkill -f "$TEST_DERIVED/Build/Products/Debug/QuickEdit.app/Contents/MacOS/QuickEdit" 2>/dev/null || true
    pkill -f "$TEST_DERIVED/Build/Products/Debug/QuickEditUITests-Runner.app/Contents/MacOS/QuickEditUITests-Runner" 2>/dev/null || true
    grep -E "^Test Case .*(failed|skipped)|: error: " "$log" | head -30 >&2 || true

    [ -d "$results" ] || die "no result bundle at $results (xcodebuild exit $status)"
    local summary
    summary="$(xcrun xcresulttool get test-results summary --path "$results" --compact)" \
        || die "xcresulttool could not read $results"
    local counts
    counts="$(python3 -I -c '
import json, sys
s = json.loads(sys.stdin.read())
print(s.get("totalTestCount", 0), s.get("passedTests", 0), s.get("failedTests", 0),
      s.get("skippedTests", 0), s.get("expectedFailures", 0), s.get("result", "?"))
' <<<"$summary")"
    read -r total passed failed skipped expected result <<<"$counts"
    if [ "$failed" != "0" ] || [ "$skipped" != "0" ]; then
        xcrun xcresulttool get test-results tests --path "$results" --compact | python3 -I -c '
import json, sys
def walk(node, path):
    name = node.get("name", "")
    kind = node.get("nodeType", "")
    if kind == "Test Case" and node.get("result") in ("Failed", "Skipped"):
        print("  " + node.get("result").upper() + ": " + path + name)
        for child in node.get("children", []):
            if child.get("nodeType") in ("Failure Message", "Skip Message"):
                print("      " + child.get("name", ""))
    for child in node.get("children", []):
        walk(child, path + (name + "/" if kind == "Test Suite" else ""))
for n in json.load(sys.stdin).get("testNodes", []):
    walk(n, "")
' >&2 || true
    fi
    local retried
    retried="$(grep -cE "Restarting after unexpected exit|Retrying test|Test Case .* retried" "$log" || true)"
    echo "TESTS ($label): executed=$total passed=$passed failed=$failed skipped=$skipped expected_failures=$expected result=$result"
    [ "$status" -eq 0 ] || die "xcodebuild test exited $status"
    [ "$total" -gt 0 ] || die "zero tests executed"
    [ "$failed" -eq 0 ] || die "$failed test(s) failed"
    [ "$skipped" -eq 0 ] || die "$skipped test(s) skipped"
    [ "$expected" -eq 0 ] || die "$expected expected failure(s)"
    [ "$passed" -eq "$total" ] || die "passed $passed of $total"
    [ "$retried" -eq 0 ] || die "a test was retried ($retried log lines)"
    echo "TESTS ($label): PASS $passed of $total"
}

# Runs every bench/tests/*.sh (M2 review row 7) before any Xcode work; any
# failure stops the command. QE_SHELL_TESTS_DIR overrides the folder (used by
# bench/tests/build-sh-test.sh to check this function).
run_shell_tests() {
    local dir="${QE_SHELL_TESTS_DIR:-$ROOT/bench/tests}" script name status
    local ran=0 failed=()
    for script in "$dir"/*.sh; do
        [ -e "$script" ] || continue
        name="$(basename "$script")"
        echo "shell test: $name"
        status=0
        perl -e 'alarm 900; exec @ARGV' "$script" </dev/null >"$BUILD/shell-test-$name.log" 2>&1 || status=$?
        ran=$((ran + 1))
        if [ "$status" -ne 0 ]; then
            failed+=("$name")
            tail -5 "$BUILD/shell-test-$name.log" >&2
            echo "  (exit $status, log: $BUILD/shell-test-$name.log)" >&2
        fi
    done
    [ "$ran" -gt 0 ] || die "no shell tests found in $dir"
    if [ "${#failed[@]}" -gt 0 ]; then
        echo "SHELL TESTS: FAILED: ${failed[*]}" >&2
        die "${#failed[@]} of $ran shell test(s) failed"
    fi
    echo "SHELL TESTS: PASS $ran of $ran"
}

# Mac App Store build (docs/contract.md). The archive is always made, unsigned
# for the store (-exportArchive signs it). The static checks must pass before
# the export makes the pkg. Nothing here notarizes or staples.

# has_identity LIST NAME: true when security's LIST names NAME: ("NAME: ...").
has_identity() { [[ "$1" == *"\"$2: "* ]]; }

# True when a provisioning profile named APPSTORE_PROFILE is installed (Xcode
# keeps them in one of these two folders).
profile_installed() {
    local dir file name decoded
    decoded="$(mktemp -t qe-profile)"
    for dir in "$HOME/Library/MobileDevice/Provisioning Profiles" \
        "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"; do
        [ -d "$dir" ] || continue
        for file in "$dir"/*.provisionprofile; do
            [ -e "$file" ] || continue
            if ! security cms -D -i "$file" >"$decoded" 2>/dev/null; then
                echo "WARNING: cannot read the provisioning profile $file" >&2
                continue
            fi
            name="$(/usr/libexec/PlistBuddy -c 'Print :Name' "$decoded" 2>/dev/null || true)"
            if [ "$name" = "$APPSTORE_PROFILE" ]; then rm -f "$decoded"; return 0; fi
        done
    done
    rm -f "$decoded"
    return 1
}

# write_export_options OUT INSTALLER: the store export options with this profile.
write_export_options() {
    cp "$ROOT/scripts/ExportOptions-appstore.plist" "$1" || die "copy the export options to $1"
    /usr/libexec/PlistBuddy -c "Set :provisioningProfiles:dev.yili.QuickEdit \"$APPSTORE_PROFILE\"" "$1" \
        || die "set the profile in $1"
    /usr/libexec/PlistBuddy -c "Set :installerSigningCertificate \"$2\"" "$1" || die "set the installer in $1"
}

appstore_build() {
    generate
    local version app archive log export_dir plist pkg name store_build
    local installer="" dist_ok=0 profile_ok=0 skipped="" missing=0
    version="$(sed -n 's/.*MARKETING_VERSION: *"\([^"]*\)".*/\1/p' "$ROOT/project.yml" | head -1)"
    [ -n "$version" ] || die "no MARKETING_VERSION in project.yml"
    # App Store Connect refuses a build number it has seen or a lower one, so
    # store builds use a UTC timestamp, not the commit count.
    store_build="$(date -u +%Y%m%d%H%M)"
    local codesign_ids all_ids
    codesign_ids="$(security find-identity -v -p codesigning)" || die "security find-identity -v -p codesigning"
    all_ids="$(security find-identity -v)" || die "security find-identity -v"
    if has_identity "$codesign_ids" "Apple Distribution"; then dist_ok=1; fi
    for name in "3rd Party Mac Developer Installer" "Mac Installer Distribution"; do
        if has_identity "$all_ids" "$name"; then installer="$name"; break; fi
    done
    if profile_installed; then profile_ok=1; fi

    mkdir -p "$APPSTORE_DIR"
    archive="$APPSTORE_DIR/QuickEdit.xcarchive"
    rm -rf "$archive"
    log="$APPSTORE_DIR/archive.log"
    echo "xcodebuild: Mac App Store archive, version $version build $store_build (log: $log)"
    if ! xcodebuild -project "$PROJECT" -scheme QuickEdit -configuration Release \
        -archivePath "$archive" -derivedDataPath "$APPSTORE_DIR/DerivedData" \
        "OTHER_SWIFT_FLAGS=\$(inherited) -D APPSTORE" CURRENT_PROJECT_VERSION="$store_build" \
        CODE_SIGN_IDENTITY=- archive >"$log" 2>&1; then
        grep -E ': error: |ARCHIVE FAILED' "$log" | head -20 >&2
        die "App Store archive (log: $log)"
    fi
    app="$archive/Products/Applications/QuickEdit.app"
    [ -d "$app" ] || die "no QuickEdit.app in the archive: $archive"

    if [ "$dist_ok" -eq 0 ]; then
        echo "MISSING identity: \"Apple Distribution\" (fix: install the Apple Distribution certificate for team 8Q5V8XK85Y, then run again)" >&2
        skipped+="identity \"Apple Distribution\"; "; missing=1
    fi
    if [ -z "$installer" ]; then
        echo "MISSING identity: \"3rd Party Mac Developer Installer\" (fix: install that installer certificate, or Mac Installer Distribution, for team 8Q5V8XK85Y, then run again)" >&2
        skipped+="identity \"3rd Party Mac Developer Installer\"; "; missing=1
    fi
    if [ "$profile_ok" -eq 0 ]; then
        echo "MISSING provisioning profile: \"$APPSTORE_PROFILE\" (fix: create a Mac App Store profile for dev.yili.QuickEdit, install it, or set QE_APPSTORE_PROFILE to its name)" >&2
        skipped+="provisioning profile \"$APPSTORE_PROFILE\"; "; missing=1
    fi
    if [ "$missing" -eq 1 ]; then
        echo "archive OK, store signing skipped: ${skipped%; }. Archive: $archive" >&2
        exit 2
    fi

    echo "APP STORE CHECK: $app"
    "$ROOT/scripts/appstore-check.sh" "$app" || die "scripts/appstore-check.sh failed; nothing exported"

    export_dir="$APPSTORE_DIR/export"
    rm -rf "$export_dir"
    plist="$APPSTORE_DIR/ExportOptions.plist"
    write_export_options "$plist" "$installer"
    log="$APPSTORE_DIR/export.log"
    echo "xcodebuild: -exportArchive (log: $log)"
    if ! xcodebuild -exportArchive -archivePath "$archive" -exportPath "$export_dir" \
        -exportOptionsPlist "$plist" >"$log" 2>&1; then
        grep -E ': error: |EXPORT FAILED' "$log" | head -20 >&2
        die "-exportArchive (log: $log)"
    fi
    [ -f "$export_dir/QuickEdit.pkg" ] || die "no QuickEdit.pkg in $export_dir"
    mkdir -p "$PKG_DIR"
    pkg="$PKG_DIR/QuickEdit-$version-appstore.pkg"
    rm -f "$pkg"
    mv "$export_dir/QuickEdit.pkg" "$pkg"
    echo "appstore: $pkg ($(stat -f %z "$pkg") bytes)"
}

cmd="${1:-release}"
case "$cmd" in
    release|"")
        release_build
        ;;
    test)
        mkdir -p "$BUILD"
        run_shell_tests
        if ui_tests_possible; then
            QE_TEST_TIMEOUT="${QE_TEST_TIMEOUT:-2400}" run_tests "" all
        else
            run_tests "QuickEditTests" unit
            die "UI tests not run (reason above), so ./build.sh test cannot pass"
        fi
        ;;
    unit)
        mkdir -p "$BUILD"
        run_shell_tests
        run_tests "QuickEditTests" unit
        ;;
    speed)
        # M3+M5 review row 7 (M4 row 6). The same speed tests the unit run
        # has, built optimized: they then hold their real limits (the -Onone
        # unit run only checks loose bounds). Debug with -O, so @testable
        # import still works; its own derived data, removed afterwards.
        mkdir -p "$BUILD"
        TEST_DERIVED="$BUILD/DerivedData-speed-$$"
        trap 'rm -rf "$TEST_DERIVED"' EXIT
        TEST_SETTINGS=(SWIFT_OPTIMIZATION_LEVEL=-O SWIFT_COMPILATION_MODE=wholemodule ENABLE_HARDENED_RUNTIME=NO)
        # The 1 GB and 512 MB open tests (M8, vote V3) run only with this
        # set; they make their files in a temp folder and delete them.
        export TEST_RUNNER_QE_BIG_FILE_TESTS=1
        run_tests "QuickEditTests/LargeFileSpeedTests/testOneGigabyteOpensReadOnlyWithinTheLimits QuickEditTests/LargeFileSpeedTests/testHalfGigabyteOpensEditableWithinTheLimits QuickEditTests/LargeFileSpeedTests/testOneGigabyteReloadStaysWithinTheLimits QuickEditTests/LinePanelTests/testSelectLineOneMillionIn100MB QuickEditTests/LinePanelTests/testSelectLineBackNearlyOneMillionIn100MB QuickEditTests/PageModeTests/testTenMegabyteSwitchTime QuickEditTests/WrapToPageStallTests/testTenMegabyteNoStallAfterSwitch QuickEditTests/PrintTests/testTenMegabyteExportKeepsTheWindowResponsive QuickEditTests/PrintTests/testTenMegabyteExportInWrapToPageKeepsTheWindowResponsive QuickEditTests/PrintTests/testTenMegabyteExportInWrapToPageStaysUnderTwiceTheText QuickEditTests/PlainTextIOTests/testLineEndingCountOf100MBIsFast QuickEditTests/TypingSpeedTests/testWrapToPageTypingAtTheStartOf100MB QuickEditTests/TypingSpeedTests/testTypingAtTheEndOf10MBDefaultView QuickEditTests/TypingSpeedTests/testReturnNearTheStartOf49MBIndexed QuickEditTests/TypingSpeedTests/testPasting10MBIntoAnEmptyDocument" speed
        echo "SPEED (medians, limits in brackets):"
        grep -E "^Select Line 1,000,000 in 100 MB" "$TEST_LOG" | head -1 | sed -E 's/.*(median [0-9.]+ ms).*/  Select Line forward, 1,000,000 lines of 100 MB: \1 [200 ms]/'
        grep -E "^Select Line -999999 from the end" "$TEST_LOG" | head -1 | sed -E 's/.*(median [0-9.]+ ms).*/  Select Line backward, -999999 from the end: \1 [200 ms]/'
        grep -E "^M5-TIMING" "$TEST_LOG" | head -1 | sed -E 's/.*switch to page ms: [^;]* median ([0-9.]+);.*/  Wrap to Page switch, 10 MB: median \1 ms [300 ms]/'
        grep -E "^M8-N3" "$TEST_LOG" | head -1 | sed -E 's/.*(longest main-thread gap [0-9.]+ ms).*/  Wrap to Page, 3 s after the 10 MB switch: \1 [100 ms]/'
        grep -E "^M8-N6 10 MB Wrap to Window export" "$TEST_LOG" | head -1 | sed -E 's/.*(longest main-thread gap [0-9.]+ ms); (peak footprint [^ ]+ MB) \(text ([0-9]+) MB.*/  10 MB export, Wrap to Window: \1 [100 ms]; \2 [2x the \3 MB text]/'
        grep -E "^M8-N6 10 MB Wrap to Page export: " "$TEST_LOG" | head -1 | sed -E 's/.*(longest main-thread gap [0-9.]+ ms); (peak footprint [^ ]+ MB).*/  10 MB export, Wrap to Page, pages laid out meanwhile: \1 [100 ms]; \2 (no limit: holds the pages too)/'
        grep -E "^M8-N6 10 MB Wrap to Page export after its pages" "$TEST_LOG" | head -1 | sed -E 's/.*(peak footprint [^ ]+ MB) \(text ([0-9]+) MB in memory\); the ([0-9]+) pages themselves ([^ ]+ MB).*/  10 MB export, Wrap to Page, pages laid out first: \1 [2x the \2 MB text]; the \3 pages took \4/'
        grep -E "^M8-N2 line-ending count" "$TEST_LOG" | sed -E 's/^M8-N2 line-ending count, 100 MB of ([A-Z]+) lines: ([0-9.]+ ms).*/  Line-ending count, 100 MB of \1 lines: \2 [100 ms]/'
        grep -E "^slow keys.*M8-N7 100 MB Wrap to Page typing at the start" "$TEST_LOG" | head -1 | sed -E 's/.*total p50 ([0-9.]+) p95 ([0-9.]+) .*/  Wrap to Page typing at the start of 100 MB: p50 \1 ms, p95 \2 ms [p95 8 ms]/'
        # 1.2.0: typing with the gutter and the map, Return in a fully
        # indexed 49 MB file, and a 10 MB paste.
        grep -E "^slow keys.*M12-TYPING 10 MB typing at the end, default view" "$TEST_LOG" | head -1 | sed -E 's/.*total p50 ([0-9.]+) p95 ([0-9.]+) .*/  Typing at the end of 10 MB, gutter and map on: p50 \1 ms, p95 \2 ms [p95 8 ms]/'
        grep -E "^slow keys.*M12-RETURN" "$TEST_LOG" | head -1 | sed -E 's/.*total p50 ([0-9.]+) p95 ([0-9.]+) .*/  Return near the start of 49 MB, fully indexed: p50 \1 ms, p95 \2 ms [p95 8 ms]/'
        grep -E "^M12-PASTE" "$TEST_LOG" | head -1 | sed -E 's/^M12-PASTE 10 MB into an empty document: total ([^;]*);.*/  Paste 10 MB into an empty document: \1 [200 ms]/'
        grep -E "^M8-V3 (1024|512) MB open" "$TEST_LOG" | sed -E 's/^M8-V3 ([0-9]+) MB open.*usable ([0-9]+ ms).*longest main-thread block \(window and first display\) ([0-9.]+ ms).*idle after ([0-9.]+ ms); first scroll ([0-9.]+ ms).*first key ([0-9.]+ ms); peak footprint ([0-9]+ MB).*read-only ([a-z]+) .*/  Open \1 MB (read-only \8): usable \2; main-thread block \3, idle gap \4, first scroll \5, first key \6 [200 ms]; peak \7 [1536 MB]/'
        # The limits apply only when the tests saw an optimized build.
        [ "$(grep -cE '^Select Line .*optimized \(-O\)' "$TEST_LOG")" -eq 2 ] \
            || die "the Select Line tests did not run optimized (log: $TEST_LOG)"
        grep -qE '^M5-TIMING.*optimized: true' "$TEST_LOG" \
            || die "the Wrap to Page test did not run optimized (log: $TEST_LOG)"
        grep -qE '^M8-N3.*optimized: true' "$TEST_LOG" \
            || die "the Wrap to Page stall test did not run optimized (log: $TEST_LOG)"
        [ "$(grep -cE '^M8-N6 10 MB .* export.*optimized: true' "$TEST_LOG")" -eq 3 ] \
            || die "the three 10 MB export tests did not run optimized (log: $TEST_LOG)"
        [ "$(grep -cE '^M8-N2 line-ending count.*optimized: true' "$TEST_LOG")" -eq 2 ] \
            || die "the line-ending count test did not run optimized (log: $TEST_LOG)"
        grep -qE 'M8-N7 100 MB Wrap to Page typing at the start.*optimized: true' "$TEST_LOG" \
            || die "the Wrap to Page typing test did not run optimized (log: $TEST_LOG)"
        [ "$(grep -cE '(M12-TYPING 10 MB typing at the end, default view|M12-RETURN|^M12-PASTE).*optimized: true' "$TEST_LOG")" -eq 3 ] \
            || die "the three 1.2.0 speed tests did not run optimized (log: $TEST_LOG)"
        grep -E "^M8-V3 1024 MB reload" "$TEST_LOG" | sed -E 's/^M8-V3 1024 MB reload, n=3 medians: (longest main-thread block [0-9.]+ ms).*(peak footprint [0-9]+ MB).*(clone at open [0-9.]+ ms).*(Save panel setup [0-9.]+ ms).*/  Reload 1024 MB: \1 [200 ms]; \2 [1536 MB]; \3; \4 [200 ms]/'
        grep -qE '^M8-V3 1024 MB reload.*optimized: true' "$TEST_LOG" \
            || die "the 1 GB reload test did not run optimized (log: $TEST_LOG)"
        [ "$(grep -cE '^M8-V3 (1024|512) MB open.*optimized: true' "$TEST_LOG")" -eq 2 ] \
            || die "the 1 GB and 512 MB open tests did not run optimized (log: $TEST_LOG)"
        echo "SPEED: PASS"
        ;;
    quick)
        # The check for each change (user decisions U6, 2026-10-25: under 10
        # minutes). The full run (./build.sh test, about 25 min) stays for releases.
        # Keeps: the raw-typing lint; every unit test class but the typing
        # speed one; the UI tests in QUICK_UI_TESTS, which guard file bytes
        # and the open, type, save, close and find flows, plus the sandbox's
        # user-picked file paths; and the UI test classes in QUICK_UI_CLASSES.
        # Leaves out: launchbench-test.sh (4.5 min, checks the race harness),
        # build-sh-test.sh, sandbox-release-test.sh (a Release build),
        # TypingSpeedTests, the slow layout, encoding panel, PDF, restoration
        # and screenshot UI tests, and the other SandboxUITests.
        # Every listed UI test and class must run at least one test, and the
        # UI tests must run at all (M9 review row 2).
        mkdir -p "$BUILD"
        QE_SHELL_TESTS_DIR="$BUILD/quick-shell-tests"
        rm -rf "$QE_SHELL_TESTS_DIR"; mkdir -p "$QE_SHELL_TESTS_DIR"
        ln -s "$ROOT/bench/tests/raw-typing-lint-test.sh" "$QE_SHELL_TESTS_DIR/"
        export QE_SHELL_TESTS_DIR
        run_shell_tests
        quick=""
        for file in "$ROOT"/QuickEditTests/*Tests.swift; do
            name="$(basename "$file" .swift)"
            [ "$name" = TypingSpeedTests ] && continue
            quick+=" QuickEditTests/$name"
        done
        QUICK_UI_TESTS="OpenTypeSaveTests/testOpenTypeSaveExistingFile
            OpenTypeSaveTests/testNewDocumentSaveAs
            OpenTypeSaveTests/testSaveBoundaryUndoAndQuitKeepsEdits
            DocumentLifeTests/testClosingAnEditedUntitledDocumentAsksAndDeleteCloses
            DocumentLifeTests/testClosingANamedEditedDocumentSavesWithoutAsking
            ExternalChangeTests/testEditedDocumentShowsConflictOnSave
            FindAndLineTests/testTypingInFindBarFindsAMatch
            FindAndLineTests/testCopyPasteUndoRedoCutInTheKeyWindow
            WindowsAndMenusTests/testOpenRecentListsAnOpenedFile
            TabUITests/testNewTabNextPreviousAndCloseTab
            SandboxUITests/testOutsideFilePickedInOpenPanelSavesAndReopensFromOpenRecent
            SandboxUITests/testOutsideFileSavesRevertsAndExportsAPDF"
        QUICK_UI_CLASSES="ShortcutUITests AccessibilityAuditTests"
        ui_ok=0
        ui_tests_possible && ui_ok=1
        [ "$ui_ok" -eq 1 ] || die "UI tests cannot run (reason above), so ./build.sh quick cannot pass"
        for t in $QUICK_UI_TESTS $QUICK_UI_CLASSES; do quick+=" QuickEditUITests/$t"; done
        QE_TEST_TIMEOUT="${QE_TEST_TIMEOUT:-600}" run_tests "$quick" quick
        for t in $QUICK_UI_TESTS $QUICK_UI_CLASSES; do
            pattern="Test Case '-\\[QuickEditUITests\\.${t%%/*}"
            [[ "$t" == */* ]] && pattern+=" ${t#*/}\\]"
            grep -qE "$pattern.*' passed" "$TEST_LOG" || die "listed UI test $t did not run (log: $TEST_LOG)"
        done
        echo "QUICK: every listed UI test ran"
        ;;
    uicheck)
        # Only the check that ./build.sh test runs before any UI test.
        ui_tests_possible || die "UI tests cannot run (reason above)"
        echo "UI TESTS: possible (screen unlocked, Automation Mode can turn on)"
        ;;
    only)
        shift
        [ "$#" -gt 0 ] || die "usage: ./build.sh only <Target[/Class[/method]]>..."
        if [[ "$*" == *QuickEditUITests* ]]; then ui_tests_possible || die "UI tests not run (reason above)"; fi
        run_tests "$*" only
        ;;
    dist)
        name="${2:-}"
        [[ "$name" =~ ^[0-9A-Za-z][0-9A-Za-z._-]*$ ]] || die "usage: ./build.sh dist <name> [--skip-tests] (for example 1.0)"
        if [ "${3:-}" = "--skip-tests" ]; then
            SKIP_WARNING="WARNING: --skip-tests given; packaging WITHOUT running the tests (root use only)"
            echo "$SKIP_WARNING" >&2
            # Repeat it as the last line, whether packaging works or fails.
            trap 'echo "$SKIP_WARNING" >&2' EXIT
        else
            ui_tests_possible || die "UI tests cannot run here (reason above); refusing to package"
            QE_TEST_TIMEOUT="${QE_TEST_TIMEOUT:-2400}" run_tests "" all
        fi
        release_build
        mkdir -p "$ROOT/builds"
        dmg="$ROOT/builds/QuickEdit-$name.dmg"
        # Releases are DMGs (M10 n3). A zip of the same name from an older
        # dist run would make make-dmg.sh's zip guard fail, so it goes first.
        rm -f "$ROOT/builds/QuickEdit-$name.zip"
        dmg_flags=()
        if [ "$SIGNED_DEVID" -eq 1 ]; then
            echo "NOTARIZE: the app and the DMG (profile $NOTARY_PROFILE)"
        else
            dmg_flags=(--no-notarize)
            echo "NOTARIZE: skipped (keychain locked); the DMG is not signed"
        fi
        QE_DEVID="$DEVID" NOTARY_PROFILE="$NOTARY_PROFILE" \
            "$ROOT/scripts/make-dmg.sh" "$APP" "$dmg" ${dmg_flags[@]+"${dmg_flags[@]}"} || die "make-dmg.sh"
        echo "dist: $dmg ($(stat -f %z "$dmg") bytes)"
        ;;
    appstore)
        appstore_build
        ;;
    *)
        die "unknown command '$cmd' (use: release, test, unit, quick, only, speed, dist <name>, appstore)"
        ;;
esac
