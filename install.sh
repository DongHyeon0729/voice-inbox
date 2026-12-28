#!/bin/sh
set -eu
cd "$(dirname "$0")"
app="/Applications/말메모.app"
if pgrep -x VoiceInbox >/dev/null; then
    echo "먼저 메뉴 막대에서 말메모를 종료하세요." >&2
    exit 1
fi
if [ -e "$app" ] && [ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" != com.eastchord.VoiceInbox ]; then
    echo "Another app uses $app." >&2
    exit 1
fi
swift build -c release
stage="$(mktemp -d)"
trap 'if [ ! -e "$stage/previous.app" ]; then rm -rf "$stage"; fi' EXIT
bundle="$stage/말메모.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp .build/release/VoiceInbox "$bundle/Contents/MacOS/"
cp Resources/Info.plist "$bundle/Contents/"
cp Resources/AppIcon.icns Resources/transcribe.py "$bundle/Contents/Resources/"
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
Setup/prepare.sh
if [ -d "$app" ]; then
    mv "$app" "$stage/previous.app"
fi
if ! mv "$bundle" "$app"; then
    if [ -d "$stage/previous.app" ]; then mv "$stage/previous.app" "$app"; fi
    exit 1
fi
rm -rf "$stage/previous.app"
echo "설치 완료: $app"
