#!/bin/bash
# Checks scripts/appstore-check.sh (App Store prep) on tiny fake .app
# bundles: a good one passes, and each broken one fails on its own check.
#   bench/tests/appstore-check-test.sh
# The fake apps are signed ad-hoc (codesign -s -) with their entitlements.
# Binaries with a marker string are compiled with clang (no bytes are
# appended to a signed file). The store-signed cases put a fake codesign on
# PATH that reports "Authority=Apple Distribution"; nothing is signed for the
# store, built, or uploaded.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CHECK="$ROOT/scripts/appstore-check.sh"
WORK="$(mktemp -d -t qe-appstore-check-test)"
trap 'rm -rf "$WORK"' EXIT
fails=0
pass() { echo "PASS: $*"; }
fail() { echo "FAIL: $*"; fails=$((fails + 1)); }

# The version the fixtures carry: MARKETING_VERSION from project.yml.
PROJECT_VERSION="$(sed -n 's/.*MARKETING_VERSION: *"\([^"]*\)".*/\1/p' "$ROOT/project.yml" | head -1)"
[ -n "$PROJECT_VERSION" ] || { echo "no MARKETING_VERSION in project.yml" >&2; exit 1; }

# Entitlements files. make_ent NAME BODY writes sandbox-free plist bodies.
make_ent() {
    {
        echo '<?xml version="1.0" encoding="UTF-8"?>'
        echo '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">'
        echo '<plist version="1.0"><dict>'
        printf '%s\n' "$2"
        echo '</dict></plist>'
    } >"$WORK/$1.entitlements"
}
SANDBOX='<key>com.apple.security.app-sandbox</key><true/><key>com.apple.security.files.user-selected.read-write</key><true/>'
IDS='<key>com.apple.application-identifier</key><string>8Q5V8XK85Y.dev.yili.QuickEdit</string><key>com.apple.developer.team-identifier</key><string>8Q5V8XK85Y</string>'
make_ent good "$SANDBOX"
make_ent ids "$SANDBOX$IDS"
make_ent extra "$SANDBOX<key>com.apple.security.network.client</key><true/>"
make_ent sandbox-only '<key>com.apple.security.app-sandbox</key><true/>'
make_ent task-allow "$SANDBOX<key>com.apple.security.get-task-allow</key><true/>"

# Binaries: the plain one, and three compiled with a marker string in a used global.
make_bin() { # make_bin NAME TEXT
    printf 'int main(void) { return 0; }\n__attribute__((used)) static const char marker[] = "%s";\n' "$2" >"$WORK/$1.c"
    clang -o "$WORK/$1-bin" "$WORK/$1.c" || { echo "clang failed for $1" >&2; exit 1; }
}
make_bin selector '_setMenuName:'
make_bin hook '-QETestExposeSelection'
make_bin textedit 'TextEdit'
make_bin appkitname 'NSControlTextEditingDelegate'
make_bin launchswitch '-QEOpenPath'
make_bin launchlog 'QUICKEDIT_LAUNCH_LOG'
make_bin fastpadlog 'FASTPAD_LAUNCH_LOG'

# Fake codesign: with QE_FAKE_AUTHORITY set, `codesign -dvv` reports a store
# signature; everything else goes to the real codesign.
mkdir -p "$WORK/bin"
cat >"$WORK/bin/codesign" <<'FAKE'
#!/bin/bash
if [ -n "${QE_FAKE_AUTHORITY:-}" ] && [[ " $* " == *" -dvv "* ]]; then
    echo "Authority=$QE_FAKE_AUTHORITY" >&2
    exit 0
fi
exec /usr/bin/codesign "$@"
FAKE
chmod +x "$WORK/bin/codesign"

# Every case starts from this good app; a case changes one setting.
reset_fixture() {
    VERSION="$PROJECT_VERSION" CATEGORY=yes ENCRYPT=false BIN_SRC=/usr/bin/true PRIVACY=yes CAR=yes
    SIGN=yes ENT="$WORK/good.entitlements" PROFILE=no
    unset QE_FAKE_AUTHORITY
}

write_info() { # write_info FILE
    {
        echo '<?xml version="1.0" encoding="UTF-8"?>'
        echo '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">'
        echo '<plist version="1.0"><dict>'
        echo '<key>CFBundleExecutable</key><string>QuickEdit</string>'
        echo '<key>CFBundleIdentifier</key><string>dev.yili.QuickEdit</string>'
        echo "<key>CFBundleShortVersionString</key><string>$VERSION</string>"
        echo '<key>CFBundleVersion</key><string>1</string>'
        [ "$CATEGORY" = yes ] && echo '<key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>'
        [ "$ENCRYPT" = none ] || echo "<key>ITSAppUsesNonExemptEncryption</key><$ENCRYPT/>"
        echo '</dict></plist>'
    } >"$1"
}

write_privacy() { # write_privacy FILE
    cat >"$1" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
	<key>NSPrivacyTracking</key>
	<false/>
</dict></plist>
PLIST
}

# make_app NAME: builds a fake app from the current settings and prints its path.
make_app() {
    local app="$WORK/$1/QuickEdit.app"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
    cp "$BIN_SRC" "$app/Contents/MacOS/QuickEdit"
    write_info "$app/Contents/Info.plist"
    [ "$PRIVACY" = yes ] && write_privacy "$app/Contents/Resources/PrivacyInfo.xcprivacy"
    [ "$CAR" = yes ] && printf 'placeholder\n' >"$app/Contents/Resources/Assets.car"
    [ "$PROFILE" = yes ] && printf 'profile\n' >"$app/Contents/embedded.provisionprofile"
    if [ "$SIGN" = yes ]; then
        /usr/bin/codesign --force --sign - --entitlements "$ENT" "$app" >/dev/null 2>&1 \
            || { echo "fixture $1: codesign failed" >&2; exit 1; }
    fi
    printf '%s' "$app"
}

# run_check APP: sets out and status. The fake codesign comes first on PATH.
run_check() {
    out="$(PATH="$WORK/bin:$PATH" "$CHECK" "$1" 2>&1)"; status=$?
}

# expect_fail NAME DETAIL: the case must exit 1 and print a FAIL line naming DETAIL.
expect_fail() {
    local name="$1" detail="$2" app
    app="$(make_app "$name")"
    run_check "$app"
    if [ "$status" -eq 1 ] && grep -q "^FAIL: .*$detail" <<<"$out"; then
        pass "$name fails the check for $detail"
    else
        fail "$name (want exit 1 and a FAIL for '$detail', got exit $status): $(tail -3 <<<"$out")"
    fi
}

# expect_pass NAME: the case must exit 0 with no FAIL line.
expect_pass() {
    local name="$1" app
    app="$(make_app "$name")"
    run_check "$app"
    if [ "$status" -eq 0 ] && ! grep -q '^FAIL' <<<"$out"; then
        pass "$name passes and exits 0"
    else
        fail "$name (exit $status): $(tail -4 <<<"$out")"
    fi
}

# 1. The good app passes every check, with a summary line.
reset_fixture
expect_pass good
app="$WORK/good/QuickEdit.app"
run_check "$app"
grep -q '^PASS: no test hook strings' <<<"$out" && pass "the good app has no QETest strings" \
    || fail "no PASS line for the test hook check"
grep -q 'SUMMARY: .* 0 fail' <<<"$out" && pass "the run ends with a summary line" \
    || fail "no summary line with 0 fail"

# 2. Entitlements: the sandbox pair; the two identifiers are allowed; debug and extra keys fail.
reset_fixture; ENT="$WORK/ids.entitlements"
expect_pass ids-entitlements
reset_fixture; ENT="$WORK/extra.entitlements"
expect_fail extra-entitlement "unexpected com.apple.security.network.client"
reset_fixture; ENT="$WORK/sandbox-only.entitlements"
expect_fail sandbox-only "entitlements"
reset_fixture; ENT="$WORK/task-allow.entitlements"
expect_fail get-task-allow "get-task-allow"
reset_fixture; SIGN=no
expect_fail unsigned-app "entitlements"

# 3. A store-signed app needs both identifiers and the embedded profile.
reset_fixture; export QE_FAKE_AUTHORITY="Apple Distribution: Yi Li (8Q5V8XK85Y)"; ENT="$WORK/good.entitlements"
expect_fail store-no-identifiers "com.apple.application-identifier"
reset_fixture; export QE_FAKE_AUTHORITY="Apple Distribution: Yi Li (8Q5V8XK85Y)"; ENT="$WORK/ids.entitlements"
expect_fail store-no-profile "embedded.provisionprofile"
reset_fixture; export QE_FAKE_AUTHORITY="Apple Distribution: Yi Li (8Q5V8XK85Y)"; ENT="$WORK/ids.entitlements"; PROFILE=yes
expect_pass store-signed-complete

# 4. No private selector strings in the executable.
reset_fixture; BIN_SRC="$WORK/selector-bin"
expect_fail private-selector "private selector"

# 4b. No test-only launch switches or launch-log variables in the store binary.
reset_fixture; BIN_SRC="$WORK/launchswitch-bin"
expect_fail launch-switch "-QEOpenPath"
reset_fixture; BIN_SRC="$WORK/launchlog-bin"
expect_fail launch-log-variable "QUICKEDIT_LAUNCH_LOG"
reset_fixture; BIN_SRC="$WORK/fastpadlog-bin"
expect_fail fastpad-log-variable "FASTPAD_LAUNCH_LOG"

# 5. No test hook strings (TestHooks is DEBUG-only, so any QETest string fails).
reset_fixture; BIN_SRC="$WORK/hook-bin"
expect_fail test-hook-string "QETest"

# 6. "TextEdit" is a WARN, not a failure.
reset_fixture; BIN_SRC="$WORK/textedit-bin"
app="$(make_app textedit)"; run_check "$app"
if [ "$status" -eq 0 ] && grep -q '^WARN: .*TextEdit' <<<"$out"; then
    pass "TextEdit in the executable is a WARN and exits 0"
else
    fail "TextEdit case (exit $status): $(tail -3 <<<"$out")"
fi

# 6b. AppKit names that contain the letters (NSControlTextEditingDelegate) are not a WARN.
reset_fixture; BIN_SRC="$WORK/appkitname-bin"
app="$(make_app appkitname)"; run_check "$app"
if [ "$status" -eq 0 ] && ! grep -q '^WARN: .*TextEdit' <<<"$out"; then
    pass "NSControlTextEditingDelegate is not a TextEdit WARN"
else
    fail "AppKit name case (exit $status): $(tail -3 <<<"$out")"
fi

# 7. PrivacyInfo.xcprivacy must be present.
reset_fixture; PRIVACY=no
expect_fail no-privacy-manifest "PrivacyInfo"

# 8. Info.plist: the project's version, a category, and no export-compliance question.
reset_fixture; VERSION=9.9.9
expect_fail wrong-version "CFBundleShortVersionString"
reset_fixture; CATEGORY=no
expect_fail no-category "LSApplicationCategoryType"
reset_fixture; ENCRYPT=true
expect_fail encryption-true "ITSAppUsesNonExemptEncryption"
reset_fixture; ENCRYPT=none
expect_fail encryption-missing "ITSAppUsesNonExemptEncryption"

# 9. The icon is in Assets.car.
reset_fixture; CAR=no
expect_fail no-assets-car "Assets.car"

# 10. Not an app is a usage error (exit 2), not a pass.
run_check "$WORK/not-an-app"
[ "$status" -eq 2 ] && pass "a missing .app path is a usage error (exit 2)" \
    || fail "missing .app path (exit $status): $(tail -2 <<<"$out")"

echo "appstore-check-test: $fails failure(s)"
[ "$fails" -eq 0 ]
