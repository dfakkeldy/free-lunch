#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Scripts/check-exported-ipa.sh IPA_PATH
#
# Checks an App Store .ipa exported from a Scripts/archive-release.sh archive
# before anything uploads it: every app and extension verifies, is signed for
# distribution, and still carries every entitlement its target declares
# (HealthKit, and the app group once the complication ships). The archive is
# signed ad hoc and the export re-signs it, so a dropped entitlement would
# otherwise show up only as a broken Health prompt on a tester's phone or
# watch. The bundle list is Scripts/release-bundles.sh, shared with the
# archive script. Ported from Burly's copy (dfakkeldy/burly#45).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

fail() {
  echo "check-exported-ipa: FAIL: $*" >&2
  exit 1
}

[[ $# -eq 1 ]] || fail "usage: $0 IPA_PATH"
IPA="$1"
[[ -f "$IPA" ]] || fail "no such .ipa: $IPA"

# shellcheck source=Scripts/release-bundles.sh
. "$REPO_ROOT/Scripts/release-bundles.sh"
release_bundles "Payload" "$REPO_ROOT"

WORK="$(mktemp -d -t freelunch-ipa-check)"
trap 'rm -rf "$WORK"' EXIT
ditto -x -k "$IPA" "$WORK"

for rel in "${BUNDLE_PATHS[@]}"; do
  [[ -d "$WORK/$rel" ]] || fail ".ipa has no $rel"
done
PHONE_APP="$WORK/${BUNDLE_PATHS[${#BUNDLE_PATHS[@]}-1]}"

codesign --verify --deep --strict "$PHONE_APP" || fail "codesign --verify failed"

check_bundle() {
  local rel="$1" declared="$2" bundle signed
  bundle="$WORK/$rel"
  local details
  details="$(codesign -dvv "$bundle" 2>&1)" || fail "cannot read the signature of $rel"
  # Not a pipe: under pipefail, grep -q quitting at its first match could
  # fail the check with codesign's SIGPIPE.
  grep -q '^Authority=Apple Distribution: ' <<< "$details" \
    || fail "$rel is not signed with an Apple Distribution certificate"
  signed="$WORK/$(basename "$bundle").entitlements.plist"
  codesign -d --entitlements - --xml "$bundle" 2>/dev/null > "$signed" \
    || fail "cannot read the entitlements of $rel"
  # Every declared key with its declared value. The export adds its own keys
  # (application-identifier, team, beta-reports-active); those are fine.
  /usr/bin/python3 -I - "$declared" "$signed" "$rel" <<'PY'
import plistlib, sys
declared_path, signed_path, name = sys.argv[1:]
with open(declared_path, "rb") as f:
    declared = plistlib.load(f)
with open(signed_path, "rb") as f:
    signed = plistlib.load(f)
missing = [key for key, value in declared.items() if signed.get(key) != value]
if missing:
    sys.exit(f"check-exported-ipa: FAIL: {name} lost declared entitlements: {', '.join(missing)}")
if signed.get("get-task-allow") is True:
    sys.exit(f"check-exported-ipa: FAIL: {name} is signed debuggable (get-task-allow)")
print(f"check-exported-ipa: {name}: distribution-signed, keeps {', '.join(sorted(declared))}")
PY
}

for i in "${!BUNDLE_PATHS[@]}"; do
  check_bundle "${BUNDLE_PATHS[$i]}" "${BUNDLE_ENTITLEMENTS[$i]}"
done
echo "check-exported-ipa: OK: $(basename "$IPA")"
