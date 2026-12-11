#!/bin/sh
# Builds an unsigned (ad-hoc) universal "Pocket Rig Scheduler.app" in the folder given.
set -eu
src=$(cd "$(dirname "$0")" && pwd)
out=${1:?usage: build.sh <output folder>}
app="$out/Pocket Rig Scheduler.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$src/Info.plist" "$app/Contents/Info.plist"
clang -Os -Wall -Werror -arch arm64 -arch x86_64 -mmacosx-version-min=11.0 -o "$app/Contents/MacOS/pocketrig-scheduler" "$src/scheduler.c"
codesign --force --sign - "$app"
echo "$app"
