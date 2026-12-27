#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# Builds the package and assembles build/vimaction.app.
#
# Usage: scripts/bundle.sh [debug|release]
#
# Environment:
#   VIMACTION_SIGN_IDENTITY  Code signing identity. Defaults to "-" (ad hoc). An ad hoc signature
#                            changes on every build, so macOS asks for the permissions again;
#                            a stable identity from the keychain avoids that.
set -euo pipefail

configuration="${1:-debug}"
case "$configuration" in
  debug | release) ;;
  *)
    echo "usage: $0 [debug|release]" >&2
    exit 64
    ;;
esac

root="$(cd "$(dirname "$0")/.." && pwd)"
identity="${VIMACTION_SIGN_IDENTITY:--}"
app="$root/build/vimaction.app"
build_flags=(-c "$configuration" --arch arm64)

cd "$root"
swift build "${build_flags[@]}" --product vimaction
binary="$(swift build "${build_flags[@]}" --show-bin-path)/vimaction"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/vimaction"
# Debug entries carry local paths, user name included.
strip -S "$app/Contents/MacOS/vimaction"
cp "$root/Resources/Info.plist" "$app/Contents/Info.plist"
cp "$root/Resources/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"
codesign --force --options runtime --sign "$identity" --identifier io.github.deghim.vimaction "$app"

echo "Built $app"
