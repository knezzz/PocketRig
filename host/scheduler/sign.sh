#!/bin/sh
# Builds, signs (Developer ID, hardened runtime), notarizes and staples the helper, and puts the zip where the
# app ships it from. Run it in Terminal.app: agent shells can't use the key. Commit the zip afterwards.
# Needs the notarytool keychain profile "pocketrig-notary", as the release does.
set -eu
src=$(cd "$(dirname "$0")" && pwd)
repo=${src%/host/scheduler}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
app="$work/Pocket Rig Scheduler.app"
"$src/build.sh" "$work" >/dev/null
codesign --force --options runtime --timestamp --sign "Developer ID Application" "$app"
ditto -c -k --keepParent "$app" "$work/upload.zip"
xcrun notarytool submit "$work/upload.zip" --keychain-profile pocketrig-notary --wait
xcrun stapler staple "$app"
spctl -a -vv "$app"
ditto -c -k --keepParent "$app" "$repo/assets/scheduler/PocketRigScheduler.zip"
echo "Signed helper: $repo/assets/scheduler/PocketRigScheduler.zip"
