#!/bin/sh
set -eu
cd "$(dirname "$0")"
swift build -c release
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
bundle="$stage/말메모.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources" "$stage/Setup"
cp .build/release/VoiceInbox "$bundle/Contents/MacOS/"
cp Resources/Info.plist "$bundle/Contents/"
cp Resources/AppIcon.icns Resources/transcribe.py "$bundle/Contents/Resources/"
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
cp Setup/prepare.sh Setup/requirements.txt Setup/model.sha256 "$stage/Setup/"
COPYFILE_DISABLE=1 tar --no-mac-metadata --no-xattrs -czf .build/VoiceInbox.tar.gz -C "$stage" 말메모.app Setup
echo "Built $PWD/.build/VoiceInbox.tar.gz"
