#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# Packs the built and signed app into build/vimaction.dmg and writes its SHA-256.
#
# Usage: scripts/dmg.sh
#
# Build the app first, signed with a certificate:
#   VIMACTION_SIGN_IDENTITY="..." scripts/bundle.sh release
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
app="$root/build/vimaction.app"
dmg="$root/build/vimaction.dmg"

fail() {
  echo "error: $1" >&2
  exit 65
}

[ -d "$app" ] || fail "$app does not exist; run scripts/bundle.sh release first"
codesign --verify --deep --strict "$app" || fail "the signature of the app is not valid"
details="$(codesign --display --verbose=2 "$app" 2>&1)"
if grep -q "Signature=adhoc" <<<"$details"; then
  fail "the app is signed ad hoc; sign it with VIMACTION_SIGN_IDENTITY"
fi
grep -Eq "flags=0x[0-9a-f]+\([^)]*runtime" <<<"$details" || fail "the app does not have the hardened runtime"
if LC_ALL=C grep -qF -- "$HOME" "$app/Contents/MacOS/vimaction"; then
  fail "the binary holds paths of this user; build it again with scripts/bundle.sh"
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cp -R "$app" "$work/vimaction.app"
ln -s /Applications "$work/Applications"

rm -f "$dmg" "$dmg.sha256"
hdiutil create -volname vimaction -srcfolder "$work" -format UDZO "$dmg" >/dev/null
# The name alone goes into the file, so that it can be checked wherever both are downloaded.
(cd "$root/build" && shasum -a 256 vimaction.dmg >vimaction.dmg.sha256)

echo "Built $dmg"
