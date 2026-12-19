#!/bin/bash
# Builds the rootless Debian package for Sileo from a built Mandarin Tutor.app.
#
#   packaging/rootless/build-deb.sh <path to MandarinTutor.app> <output directory>
#
# The app is copied under /var/jb/Applications, signed with ldid using entitlements.plist,
# and packed as an iphoneos-arm64 .deb. The result is checked before the path is printed.
# Needs: ldid (LDID=...), dpkg-deb (DPKG_DEB=...), python3.
set -euo pipefail

if [[ $# -ne 2 ]]; then
    echo "Usage: $0 <MandarinTutor.app> <output-directory>" >&2
    exit 2
fi

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP="$1"
OUTPUT="$2"
LDID="${LDID:-ldid}"
DPKG_DEB="${DPKG_DEB:-dpkg-deb}"

[[ -d "$APP" && -f "$APP/Info.plist" ]] || { echo "Not an app bundle: $APP" >&2; exit 1; }
command -v "$LDID" >/dev/null || { echo "ldid is required (brew install ldid)." >&2; exit 1; }
command -v "$DPKG_DEB" >/dev/null || { echo "dpkg-deb is required (brew install dpkg)." >&2; exit 1; }

VERSION="$(python3 - "$APP/Info.plist" <<'PY'
import plistlib, sys
info = plistlib.load(open(sys.argv[1], "rb"))
print(f"{info['CFBundleShortVersionString']}-{info['CFBundleVersion']}")
PY
)"

STAGE="$(mktemp -d "${TMPDIR:-/tmp}/mandarin-tutor-deb.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
TARGET="$STAGE/var/jb/Applications/MandarinTutor.app"
mkdir -p "$STAGE/var/jb/Applications" "$STAGE/DEBIAN"
cp -R "$APP" "$TARGET"

# Anything Xcode or macOS left behind is replaced by the ldid signature below.
rm -rf "$TARGET/_CodeSignature" "$TARGET/embedded.mobileprovision"
find "$STAGE" \( -name '._*' -o -name '.DS_Store' \) -exec rm -rf {} +
find "$STAGE/var" -type d -exec chmod 755 {} +
find "$STAGE/var" -type f -exec chmod 644 {} +
chmod 755 "$TARGET/MandarinTutor"

if find "$TARGET" \( -name Frameworks -o -name PlugIns \) | grep -q .; then
    echo "The app embeds frameworks or plug-ins, which this packaging does not sign." >&2
    exit 1
fi

"$LDID" -Hsha256 -S"$HERE/entitlements.plist" "$TARGET"

# Show what the signature really contains. The validator below judges it; this is for the log.
{
    echo "-- ldid -e (entitlements read back from the signed executable)"
    "$LDID" -e "$TARGET/MandarinTutor" || true
    echo "-- ldid -h (signature hashes)"
    "$LDID" -h "$TARGET/MandarinTutor" || true
} >&2

INSTALLED_SIZE="$(du -sk "$STAGE/var" | cut -f1)"
sed -e "s|@VERSION@|$VERSION|" -e "s|@INSTALLED_SIZE@|$INSTALLED_SIZE|" \
    "$HERE/control.template" > "$STAGE/DEBIAN/control"
for script in preinst postinst prerm postrm; do
    cp "$HERE/$script" "$STAGE/DEBIAN/$script"
    chmod 755 "$STAGE/DEBIAN/$script"
done
chmod 755 "$STAGE/DEBIAN"

mkdir -p "$OUTPUT"
DEB="$OUTPUT/art.shipit.mandarintutor_${VERSION}_iphoneos-arm64.deb"
COPYFILE_DISABLE=1 "$DPKG_DEB" --root-owner-group -Zxz -b "$STAGE" "$DEB" >&2

CHECK_ARGS=(--ldid "$LDID")
[[ "${ALLOW_UNVERIFIED_SIGNATURE:-0}" == "1" ]] || CHECK_ARGS+=(--require-signature)
python3 "$HERE/rootless_tools.py" validate-deb "$DEB" "${CHECK_ARGS[@]}" >&2
echo "$DEB"
