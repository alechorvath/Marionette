#!/bin/bash
# Copyright © 2026 Turing Software, LLC
# SPDX-License-Identifier: Apache-2.0
#
# Builds Marionette for a connected device, installs it and launches it. Stops at the first step
# that fails, so that a failed build is never followed by a launch of the app already there.
#
#   install-on-device.sh [device udid] [launch arguments…]
#   install-on-device.sh -- [launch arguments…]      the device from .env
#
# The Watch app inside it is installed on the paired Watch by the iPhone, if the Watch app's
# Automatic App Install is on, or from the Watch app on the iPhone.
#
# The device and the development profiles come from .env (MARIONETTE_DEVICE,
# MARIONETTE_DEVELOPMENT_PROFILE, MARIONETTE_WATCH_DEVELOPMENT_PROFILE; see Scripts/env.sh), or from
# MARIONETTE_DEVELOPMENT_TEAM and MARIONETTE_PROVISIONING_PROFILE (the profile's UUID) when both are
# set, with MARIONETTE_WATCH_PROVISIONING_PROFILE. The profiles must cover llc.turing.Marionette,
# llc.turing.Marionette.watchkitapp and the devices; without one for the Watch app, the other has to
# cover both.
#
# With MARIONETTE_DEVELOPMENT_TEAM and MARIONETTE_BUNDLE_ID set, Xcode manages the signing instead:
# it registers that identifier, the Watch app's and the device with the team, and makes the profiles.
# It does not register the Watch: see "Installing it" in Docs/apple-watch.md.
#
# A locked device refuses the launch; the install has still succeeded.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
while IFS= read -r -d '' setting; do export "$setting"; done < <(Scripts/env.sh load)

device="${MARIONETTE_DEVICE:-}"
if [[ $# -gt 0 && "$1" != -* ]]; then
    device="$1"
    shift
fi
[[ "${1:-}" == -- ]] && shift
[[ -n "$device" ]] || { echo "No device: pass its UDID, or save the connected one with Scripts/env.sh set MARIONETTE_DEVICE --connected" >&2; exit 2; }

team="${MARIONETTE_DEVELOPMENT_TEAM:-}"
uuid="${MARIONETTE_PROVISIONING_PROFILE:-}"
watch_uuid="${MARIONETTE_WATCH_PROVISIONING_PROFILE:-$uuid}"
bundle_id="llc.turing.Marionette"
signing=()
if [[ -n "$team" && -n "${MARIONETTE_BUNDLE_ID:-}" ]]; then
    bundle_id="$MARIONETTE_BUNDLE_ID"
    signing=(-allowProvisioningUpdates -allowProvisioningDeviceRegistration CODE_SIGN_STYLE=Automatic MARIONETTE_BUNDLE_ID="$bundle_id")
elif [[ -z "$team" || -z "$uuid" ]]; then
    [[ -n "${MARIONETTE_DEVELOPMENT_PROFILE:-}" ]] || {
        echo "No development profile: save one with Scripts/env.sh set MARIONETTE_DEVELOPMENT_PROFILE <path>" >&2; exit 2; }
    read -r uuid team < <(Scripts/provisioning-profile.sh development "$MARIONETTE_DEVELOPMENT_PROFILE" "$device") || exit 1
    read -r watch_uuid _ < <(Scripts/provisioning-profile.sh --watch development \
        "${MARIONETTE_WATCH_DEVELOPMENT_PROFILE:-$MARIONETTE_DEVELOPMENT_PROFILE}") || exit 1
fi
(( ${#signing[@]} )) || signing=(CODE_SIGN_STYLE=Manual MARIONETTE_PROVISIONING_PROFILE="$uuid"
    MARIONETTE_WATCH_PROVISIONING_PROFILE="$watch_uuid")

# What xcodebuild and devicectl print can name the team, the profile and the device, and an identifier
# of one's own can name its owner.
redact() { Scripts/redact.sh --device "$device" "$team" "$uuid" "$watch_uuid" "${MARIONETTE_BUNDLE_ID:-}"; }

echo "==> Building"
xcodebuild build -project Marionette.xcodeproj -scheme Marionette -configuration Debug \
    -destination "id=$device" -derivedDataPath DerivedData-device -quiet \
    DEVELOPMENT_TEAM="$team" CODE_SIGN_IDENTITY="Apple Development" "${signing[@]}" 2>&1 | redact

echo "==> Installing"
xcrun devicectl device install app --device "$device" --quiet \
    DerivedData-device/Build/Products/Debug-iphoneos/Marionette.app 2>&1 | redact

echo "==> Launching"
if (( $# > 0 )); then
    xcrun devicectl device process launch --device "$device" --terminate-existing --quiet "$bundle_id" -- "$@" 2>&1 | redact
else
    xcrun devicectl device process launch --device "$device" --terminate-existing --quiet "$bundle_id" 2>&1 | redact
fi
