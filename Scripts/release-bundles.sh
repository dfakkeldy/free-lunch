#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Scripts/release-bundles.sh, sourced by Scripts/archive-release.sh and
# Scripts/check-exported-ipa.sh. Not run on its own.
#
# release_bundles PREFIX REPO_ROOT sets two parallel arrays, one entry per
# bundle with code that the release build ships:
#   BUNDLE_PATHS         the bundle's path under PREFIX ("Products/Applications"
#                        in an .xcarchive, "Payload" in an .ipa)
#   BUNDLE_ENTITLEMENTS  the entitlements file its target declares
#                        (CODE_SIGN_ENTITLEMENTS in project.yml)
# Nested code comes before the bundle that contains it, so signing in array
# order signs inside out; the phone app is always last.
#
# The watch complication extension is listed exactly when its entitlements
# file is in the checkout: a checkout that has the target must ship it, and
# one without it must not. Any other nested bundle fails the archive script.
# Plain indexed arrays only: macOS runs /bin/bash 3.2.

release_bundles() {
  local prefix="$1" root="$2"
  local phone="$prefix/FreeLunchPhone.app"
  local watch="$phone/Watch/FreeLunchWatch.app"
  local complication_entitlements="$root/FreeLunchWatchComplication/FreeLunchWatchComplication.entitlements"

  BUNDLE_PATHS=()
  BUNDLE_ENTITLEMENTS=()
  if [[ -f "$complication_entitlements" ]]; then
    BUNDLE_PATHS+=("$watch/PlugIns/FreeLunchWatchComplication.appex")
    BUNDLE_ENTITLEMENTS+=("$complication_entitlements")
  fi
  BUNDLE_PATHS+=("$watch" "$phone")
  BUNDLE_ENTITLEMENTS+=("$root/FreeLunchWatch/FreeLunchWatch.entitlements" "$root/FreeLunchPhone/FreeLunchPhone.entitlements")

  local file
  for file in "${BUNDLE_ENTITLEMENTS[@]}"; do
    if [[ ! -f "$file" ]]; then
      echo "release-bundles: FAIL: missing entitlements file: $file" >&2
      exit 1
    fi
  done
}
