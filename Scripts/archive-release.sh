#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Scripts/archive-release.sh ARCHIVE_PATH [XCODEBUILD_ARG ...]
#
# Archives FreeLunchPhone, with its embedded watch app, in Release for a
# generic iOS device WITHOUT a signing certificate, then signs the archived
# bundles ad hoc with their entitlements. `xcodebuild -exportArchive` with
# cloud signing does the real signing afterwards (release.yml).
#
# Why not let the archive sign: with automatic signing, archive signs with an
# Apple Development identity, and an empty CI runner has none, so
# -allowProvisioningUpdates made Apple mint a new "Apple Development: Created
# via API" certificate on every run. The team hit Apple's certificate cap on
# 2026-11-03 and archives failed (dfakkeldy/grok-bots#873). The export signs
# with the cloud-managed Apple Distribution certificate, which is not counted
# against that cap, so an archive that needs no certificate ends the problem.
#
# Why sign ad hoc by hand: an archive built with CODE_SIGNING_ALLOWED=NO
# carries no entitlements, and the export would then sign with only the base
# set it derives from the profile, silently dropping HealthKit. Ad hoc signing
# through build settings is refused for the iOS SDK, so this script signs the
# archived bundles itself, inside out, and checks the result. The export keeps
# the entitlements it finds in the ad hoc signature.
#
# Ported from Burly's Scripts/archive-release.sh (dfakkeldy/burly#45). One
# difference: Free Lunch may embed a watch complication extension, so the
# bundle list below is data, and a bundle is expected exactly when its
# target's entitlements file is in the checkout.
#
# Extra arguments go to `xcodebuild archive` unchanged (build setting
# overrides such as MARKETING_VERSION=..., or -derivedDataPath). This script
# never talks to Apple: no API key, no -allowProvisioningUpdates.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

log() { echo "archive-release: $*" >&2; }
fail() {
  echo "archive-release: FAIL: $*" >&2
  exit 1
}

[[ $# -ge 1 ]] || fail "usage: $0 ARCHIVE_PATH [XCODEBUILD_ARG ...]"
ARCHIVE="$1"
shift

# shellcheck source=Scripts/release-bundles.sh
. "$REPO_ROOT/Scripts/release-bundles.sh"
release_bundles "Products/Applications" "$REPO_ROOT"

for file in "${BUNDLE_ENTITLEMENTS[@]}"; do
  plutil -lint -s "$file" || fail "unreadable entitlements file: $file"
  # Build-setting references such as $(AppIdentifierPrefix) are expanded by
  # Xcode's own signing, which this script replaces. None are used today;
  # adding one must come with expansion here, not a silently literal value.
  if grep -q '\$[({]' "$file"; then
    fail "$file uses a build-setting reference this script does not expand"
  fi
done

log "archiving FreeLunchPhone (Release, generic iOS device, no signing certificate)"
xcodebuild archive \
  -project "$REPO_ROOT/FreeLunch.xcodeproj" \
  -scheme FreeLunchPhone \
  -configuration Release \
  -destination "generic/platform=iOS" \
  -archivePath "$ARCHIVE" \
  "$@" \
  CODE_SIGNING_ALLOWED=NO

PHONE_APP="$ARCHIVE/${BUNDLE_PATHS[${#BUNDLE_PATHS[@]}-1]}"
for rel in "${BUNDLE_PATHS[@]}"; do
  [[ -d "$ARCHIVE/$rel" ]] || fail "archive has no $rel"
done

# Refuse nested bundles nobody planned for: an app extension or a second app
# would need its own entitlements, and an embedded framework or dylib has to
# be signed before the bundle that contains it.
find_args=()
for rel in "${BUNDLE_PATHS[@]}"; do
  find_args+=(-not -path "$ARCHIVE/$rel")
done
unexpected="$(
  find "$PHONE_APP" \( -name '*.app' -o -name '*.appex' -o -name '*.framework' -o -name '*.dylib' -o -name '*.xpc' \) \
    "${find_args[@]}" -print
)"
[[ -z "$unexpected" ]] || fail "archive contains bundles this script does not sign:
$unexpected"

# Inside out: BUNDLE_PATHS lists nested code before the bundle holding it.
for i in "${!BUNDLE_PATHS[@]}"; do
  bundle="$ARCHIVE/${BUNDLE_PATHS[$i]}"
  entitlements="${BUNDLE_ENTITLEMENTS[$i]}"
  log "signing ${BUNDLE_PATHS[$i]} ad hoc with $(basename "$entitlements")"
  codesign --force --sign - --timestamp=none --generate-entitlement-der \
    --entitlements "$entitlements" "$bundle"
done

codesign --verify --deep --strict "$PHONE_APP" || fail "codesign --verify failed for the archived app"

# The signature must carry exactly the declared entitlements.
check_entitlements() {
  local rel="$1" expected="$2" actual
  actual="$(mktemp -t freelunch-entitlements)"
  codesign -d --entitlements - --xml "$ARCHIVE/$rel" 2>/dev/null > "$actual" \
    || { rm -f "$actual"; fail "cannot read entitlements of $rel"; }
  if ! diff -q <(plutil -convert xml1 -o - "$expected") <(plutil -convert xml1 -o - "$actual") > /dev/null; then
    echo "expected:" >&2; plutil -p "$expected" >&2
    echo "signed:" >&2; plutil -p "$actual" >&2
    rm -f "$actual"
    fail "$rel is not signed with $(basename "$expected")"
  fi
  rm -f "$actual"
}
for i in "${!BUNDLE_PATHS[@]}"; do
  check_entitlements "${BUNDLE_PATHS[$i]}" "${BUNDLE_ENTITLEMENTS[$i]}"
done

log "OK: $ARCHIVE is archived without a certificate and its ${#BUNDLE_PATHS[@]} bundles carry their entitlements"
