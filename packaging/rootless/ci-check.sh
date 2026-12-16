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
