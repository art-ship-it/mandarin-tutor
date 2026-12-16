#!/bin/bash
# Builds the rootless package from an archived app and checks everything that can be checked
# without an iPad: package layout, signature and entitlements, repository indexes, depictions,
# and that a later build sorts after an earlier one. Nothing is published.
#
#   packaging/rootless/ci-check.sh <MandarinTutor.app> <work directory>
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP="$1"
WORK="$2"
BASE_URL="${BASE_URL:-https://art-ship-it.github.io/mandarin-tutor/}"
TOOLS="$HERE/rootless_tools.py"
export LDID="${LDID:-ldid}"

rm -rf "$WORK"
mkdir -p "$WORK/debs"

echo "== Packaging tool tests"
python3 -m unittest discover -s "$HERE/tests" -v

echo "== Build the package from the archived app"
DEB="$("$HERE/build-deb.sh" "$APP" "$WORK/debs")"
echo "$DEB"

echo "== Independent signature check of the real executable (not ldid reading its own output)"
rm -rf "$WORK/extracted"
mkdir -p "$WORK/extracted"
dpkg-deb -x "$DEB" "$WORK/extracted"
REAL_EXE="$WORK/extracted/var/jb/Applications/MandarinTutor.app/MandarinTutor"
file "$REAL_EXE" || true
python3 "$TOOLS" inspect-signature "$REAL_EXE"
python3 "$TOOLS" dump-signature "$REAL_EXE"
if command -v codesign >/dev/null 2>&1; then
    # Apple's own tool reads the embedded entitlements; they must equal the pinned set exactly.
    : > "$WORK/codesign-entitlements.plist"
    for form in ":-" "- --xml"; do
        # shellcheck disable=SC2086
        codesign -d --entitlements $form "$REAL_EXE" > "$WORK/codesign-out.txt" 2> "$WORK/codesign-err.txt" || true
        echo "-- codesign -d --entitlements $form: stdout $(wc -c < "$WORK/codesign-out.txt") bytes, stderr:"
        cat "$WORK/codesign-err.txt"
        if grep -q "<?xml" "$WORK/codesign-out.txt"; then
            cp "$WORK/codesign-out.txt" "$WORK/codesign-entitlements.plist"
            break
        fi
    done
    if ! python3 "$TOOLS" compare-entitlements "$WORK/codesign-entitlements.plist"; then
        # Still a failure: this only prints what is needed to understand the disagreement.
        echo "Apple's codesign could not read the ldid signature. Reference signature made by codesign itself:"
        cp "$REAL_EXE" "$WORK/codesign-reference"
        codesign -f -s - --entitlements "$HERE/entitlements.plist" "$WORK/codesign-reference" 2>&1 || true
        python3 "$TOOLS" dump-signature "$WORK/codesign-reference" || true
        exit 1
    fi
    codesign -vv "$REAL_EXE" 2>&1 || echo "(codesign -vv is informational: ldid signatures are ad hoc and made for iOS)"
else
    echo "codesign is not available on this machine; skipped the second reader."
fi

echo "== Build a second, later version to check update ordering"
NEXT_APP="$WORK/next/MandarinTutor.app"
mkdir -p "$WORK/next"
cp -R "$APP" "$NEXT_APP"
python3 - "$NEXT_APP/Info.plist" <<'PY'
import plistlib, sys
path = sys.argv[1]
info = plistlib.load(open(path, "rb"))
info["CFBundleVersion"] = str(int(info["CFBundleVersion"]) + 1)
plistlib.dump(info, open(path, "wb"), fmt=plistlib.FMT_BINARY)
PY
NEXT_DEB="$("$HERE/build-deb.sh" "$NEXT_APP" "$WORK/next-debs")"
python3 "$TOOLS" build-repo --debs "$WORK/debs" --out "$WORK/repo-first" --base-url "$BASE_URL"
python3 "$TOOLS" check-upgrade --new "$NEXT_DEB" --packages "$WORK/repo-first/Packages"
if python3 "$TOOLS" check-upgrade --new "$DEB" --packages "$WORK/repo-first/Packages" >/dev/null; then
    echo "The same version must not count as an update." >&2
    exit 1
fi

echo "== Build and validate the repository holding both versions"
cp "$NEXT_DEB" "$WORK/debs/"
python3 "$TOOLS" build-repo --debs "$WORK/debs" --out "$WORK/repo" --base-url "$BASE_URL"
python3 "$TOOLS" validate-repo "$WORK/repo" --base-url "$BASE_URL" --ldid "$LDID" --require-signature
echo "Repository ready for inspection (not published): $WORK/repo"
