#!/bin/bash
set -euo pipefail

if [[ $# -ne 2 ]]; then
    echo "Usage: $0 <archived-app-path> <output-ipa-path>" >&2
    exit 2
fi

APP_PATH="$1"
IPA_PATH="$2"
EXECUTABLE_NAME="${EXECUTABLE_NAME:-MandarinTutor}"

if [[ ! -d "$APP_PATH" ]]; then
    echo "Archived app not found: $APP_PATH" >&2
    exit 1
fi
if [[ ! -f "$APP_PATH/$EXECUTABLE_NAME" ]]; then
    echo "App executable not found: $APP_PATH/$EXECUTABLE_NAME" >&2
    exit 1
fi

ARCHITECTURES="$(xcrun lipo -archs "$APP_PATH/$EXECUTABLE_NAME")"
case " $ARCHITECTURES " in
    *" arm64 "*) ;;
    *)
        echo "Expected an arm64 app executable; found: $ARCHITECTURES" >&2
        exit 1
        ;;
esac

mkdir -p "$(dirname "$IPA_PATH")"
STAGING_DIRECTORY="$(mktemp -d "${TMPDIR:-/tmp}/mandarin-tutor-ipa.XXXXXX")"
trap 'rm -rf "$STAGING_DIRECTORY"' EXIT

mkdir "$STAGING_DIRECTORY/Payload"
ditto "$APP_PATH" "$STAGING_DIRECTORY/Payload/MandarinTutor.app"
(
    cd "$STAGING_DIRECTORY"
    /usr/bin/zip -qr "$IPA_PATH" Payload
)

if ! /usr/bin/unzip -Z1 "$IPA_PATH" | grep -Fxq "Payload/MandarinTutor.app/$EXECUTABLE_NAME"; then
    echo "The IPA does not contain the expected arm64 app executable." >&2
    exit 1
fi

printf 'Created unsigned arm64 IPA: %s\n' "$IPA_PATH"
