#!/bin/bash
# Static App Store checks for a built QuickEdit.app (docs/contract.md).
#   scripts/appstore-check.sh <path-to-.app>
# Exit 0 only when every check passes; exit 1 on any FAIL; exit 2 for a usage
# error. One PASS or FAIL line per check, WARN lines for what does not fail yet,
# and a SUMMARY line. Read only: it never signs, uploads or changes the app.
# The expected version is MARKETING_VERSION in project.yml.
# bench/tests/appstore-check-test.sh runs it on fake apps.
set -uo pipefail

# Private API selectors the store rejects. A binary containing any of these
# strings fails. Add to this list; do not remove from it.
PRIVATE_SELECTORS=(
    "_setMenuName:"
    "_requestSmartNameSuggestionsForURL:"
)
# Test-only launch switches and launch-log variables. The store build compiles
# them out (#if !APPSTORE), so a binary containing any of these strings fails.
# Add to this list; do not remove from it.
TEST_LAUNCH_STRINGS=(
    "-QEOpenPath"
    "QUICKEDIT_LAUNCH_LOG"
    "FASTPAD_LAUNCH_LOG"
)
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TEST_HOOKS_SOURCE="$ROOT/QuickEdit/App/TestHooks.swift"

if [ "$#" -ne 1 ] || [ ! -d "${1:-}" ]; then
    echo "usage: scripts/appstore-check.sh <path-to-QuickEdit.app>" >&2
    exit 2
fi
app="${1%/}"
expected_version="$(sed -n 's/.*MARKETING_VERSION: *"\([^"]*\)".*/\1/p' "$ROOT/project.yml" | head -1)"
if [ -z "$expected_version" ]; then
    echo "FAILED: no MARKETING_VERSION in $ROOT/project.yml" >&2
    exit 2
fi
info="$app/Contents/Info.plist"
resources="$app/Contents/Resources"
passes=0
fails=0
warns=0
pass() { echo "PASS: $*"; passes=$((passes + 1)); }
fail() { echo "FAIL: $*"; fails=$((fails + 1)); }
warn() { echo "WARN: $*"; warns=$((warns + 1)); }
plist_get() { /usr/libexec/PlistBuddy -c "Print :$1" "$info" 2>/dev/null; }

# Store signing shows "Authority=Apple Distribution" in the signature. Then
# the store adds two entitlements and embeds the profile, and both are required.
sig_info="$(codesign -dvv "$app" 2>&1 || true)"
store_signed=no
case "$sig_info" in *"Authority=Apple Distribution"*) store_signed=yes ;; esac

# 1. Entitlements: the sandbox pair, plus the two identifiers store signing adds.
#    get-task-allow (a debug entitlement) always fails. codesign prints the
#    entitlements of an ad-hoc signature too.
ent_xml="$(mktemp -t qe-appstore-ent)"
trap 'rm -f "$ent_xml"' EXIT
codesign -d --entitlements :- "$app" >"$ent_xml" 2>/dev/null
ent_report="$(python3 -I -c '
import plistlib, sys
allowed = {"com.apple.security.app-sandbox", "com.apple.security.files.user-selected.read-write",
           "com.apple.application-identifier", "com.apple.developer.team-identifier"}
base = {"com.apple.security.app-sandbox": True, "com.apple.security.files.user-selected.read-write": True}
store_keys = ["com.apple.application-identifier", "com.apple.developer.team-identifier"]
data = open(sys.argv[1], "rb").read()
try:
    got = plistlib.loads(data) if data.strip() else {}
except Exception as error:
    print("unreadable entitlements: %s" % error)
    sys.exit(1)
problems = []
if "com.apple.security.get-task-allow" in got:
    problems.append("com.apple.security.get-task-allow is set (a debug entitlement)")
extra = sorted(set(got) - allowed)
if extra:
    problems.append("unexpected " + ", ".join(extra))
for key, want in base.items():
    if got.get(key) is not want:
        problems.append("%s is not %s" % (key, want))
if sys.argv[2] == "yes":
    for key in store_keys:
        if key not in got:
            problems.append("%s is missing (store signing adds it)" % key)
if problems:
    print("; ".join(problems))
    sys.exit(1)
' "$ent_xml" "$store_signed" 2>&1)"
if [ $? -eq 0 ]; then
    pass "entitlements are the sandbox and user-selected read-write (plus the store identifiers when store-signed)"
else
    fail "entitlements: $ent_report"
fi
if [ "$store_signed" = yes ]; then
    if [ -f "$app/Contents/embedded.provisionprofile" ]; then
        pass "store-signed app embeds its provisioning profile"
    else
        fail "store-signed app has no embedded.provisionprofile"
    fi
fi

# 2. No private selector strings and no test hooks in the executable.
exec_name="$(plist_get CFBundleExecutable)"
binary="$app/Contents/MacOS/$exec_name"
if [ -z "$exec_name" ] || [ ! -f "$binary" ]; then
    fail "no executable found (CFBundleExecutable: '${exec_name:-missing}')"
else
    found=()
    for selector in "${PRIVATE_SELECTORS[@]}"; do
        grep -a -q -F -- "$selector" "$binary" && found+=("$selector")
    done
    if [ "${#found[@]}" -eq 0 ]; then
        pass "no private selector strings in the executable"
    else
        fail "private selector strings in the executable: ${found[*]}"
    fi
    launch_found=()
    for string in "${TEST_LAUNCH_STRINGS[@]}"; do
        grep -a -q -F -- "$string" "$binary" && launch_found+=("$string")
    done
    if [ "${#launch_found[@]}" -eq 0 ]; then
        pass "no test-only launch switches or log variables in the executable"
    else
        fail "test-only launch strings in the executable: ${launch_found[*]}"
    fi
    hooks="$(grep -a -o 'QETest[A-Za-z0-9]*' "$binary" | sort -u | tr '\n' ' ')"
    if [ -z "$hooks" ]; then
        pass "no test hook strings (QETest...) in the executable"
    else
        fail "test hook strings (TestHooks is DEBUG-only) in the executable: $hooks"
    fi
fi

# 3. The privacy manifest is there and is a property list.
privacy="$resources/PrivacyInfo.xcprivacy"
if [ -f "$privacy" ] && plutil -lint "$privacy" >/dev/null 2>&1; then
    pass "PrivacyInfo.xcprivacy is present"
else
    fail "PrivacyInfo.xcprivacy is missing or not a property list"
fi

# 4. Info.plist: category, version, no export-compliance question.
if [ -n "$(plist_get LSApplicationCategoryType)" ]; then
    pass "Info.plist has LSApplicationCategoryType"
else
    fail "Info.plist has no LSApplicationCategoryType"
fi
version="$(plist_get CFBundleShortVersionString)"
if [ "$version" = "$expected_version" ]; then
    pass "CFBundleShortVersionString is $expected_version"
else
    fail "CFBundleShortVersionString is '${version:-missing}', want $expected_version"
fi
encrypt="$(plist_get ITSAppUsesNonExemptEncryption)"
if [ "$encrypt" = false ]; then
    pass "ITSAppUsesNonExemptEncryption is false"
else
    fail "ITSAppUsesNonExemptEncryption is '${encrypt:-missing}', want false"
fi

# 5. The app icon is compiled into Assets.car (a non-empty file; its content is not parsed).
if [ -s "$resources/Assets.car" ]; then
    pass "Assets.car is present (the app icon is compiled into it)"
else
    fail "Assets.car is missing or empty (the app icon is compiled into it)"
fi

# 6. "TextEdit" in the executable or resources is a WARN for now, not a failure.
# Whole word only: AppKit names such as NSControlTextEditingDelegate are fine.
textedit_word='(^|[^A-Za-z])TextEdit([^A-Za-z]|$)'
if grep -a -q -E "$textedit_word" "$binary" 2>/dev/null || grep -rq -a -E "$textedit_word" "$resources" 2>/dev/null; then
    warn "the string \"TextEdit\" appears in the executable or Resources"
fi
[ -f "$TEST_HOOKS_SOURCE" ] || fail "TestHooks.swift not found at $TEST_HOOKS_SOURCE"

echo "SUMMARY: $passes pass, $fails fail, $warns warn"
[ "$fails" -eq 0 ]
