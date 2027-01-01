#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
export SAMPLE_DIR="$(mktemp -d)"
export SAMPLE_SCRIPT="${1:-$PWD/Resources/transcribe.py}"
if ! pgrep -x VoiceInbox >/dev/null; then
    export CHECK_HOTKEY=1
fi
sample() { # language code, voice, text file
    cp "$3" "$SAMPLE_DIR/$1.txt"
    say -v "$2" -o "$SAMPLE_DIR/$1.wav" --file-format=WAVE --data-format=LEI16@16000 -f "$3"
}
sample en Samantha Tests/sample-en.txt
sample ja Kyoko Tests/sample-ja.txt
sample ko Yuna Tests/sample-ko.txt
./test.sh
