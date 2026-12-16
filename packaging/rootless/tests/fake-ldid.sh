#!/bin/bash
# Test double for ldid, used only by the unit tests on machines without the real tool.
# -S<file> <path>: appends the entitlements to the executable (an app bundle means its executable).
# -e <file>: prints them back.  -h <file>: prints a hash line.
set -e
ents=""; mode=sign
for arg in "$@"; do
    case "$arg" in
        -S*) ents="${arg#-S}" ;;
        -e) mode=ents ;;
        -h) mode=hash ;;
        -H*) ;;
        *) target="$arg" ;;
    esac
done
[[ -d "$target" ]] && target="$target/MandarinTutor"
case "$mode" in
    sign) printf '\nFAKE-LDID-ENTITLEMENTS\n' >> "$target"; cat "$ents" >> "$target" ;;
    ents) sed -n '/<?xml/,$p' "$target" ;;
    hash) echo "CDHash=0000000000000000000000000000000000000000" ;;
esac
