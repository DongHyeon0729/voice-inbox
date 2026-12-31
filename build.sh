#!/bin/sh
set -eu
cd "$(dirname "$0")"
minimum="$(plutil -extract LSMinimumSystemVersion raw Resources/Info.plist)"
# install.sh rejects old systems before downloading, so it cannot read the plist.
if ! grep -qx "minimum_macos=${minimum%%.*}" install.sh; then
    echo "install.sh and Resources/Info.plist disagree on the minimum macOS version." >&2
    exit 1
fi
swift build -c release
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
bundle="$stage/Voice Inbox.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources" "$stage/Setup"
cp .build/release/VoiceInbox "$bundle/Contents/MacOS/"
# Debug symbols and tar owners would publish the account name and folders of this Mac.
strip -S "$bundle/Contents/MacOS/VoiceInbox"
cp Resources/Info.plist "$bundle/Contents/"
cp Resources/AppIcon.icns Resources/transcribe.py "$bundle/Contents/Resources/"
plutil -lint -s Resources/ko.lproj/*.strings
cp -R Resources/ko.lproj "$bundle/Contents/Resources/"
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
cp Setup/prepare.sh Setup/requirements.txt Setup/model.sha256 "$stage/Setup/"
COPYFILE_DISABLE=1 tar --no-mac-metadata --no-xattrs --uid 0 --gid 0 --uname '' --gname '' -czf .build/VoiceInbox.tar.gz -C "$stage" 'Voice Inbox.app' Setup
echo "Built $PWD/.build/VoiceInbox.tar.gz"
