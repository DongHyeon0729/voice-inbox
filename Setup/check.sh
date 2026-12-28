#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
export SAMPLE_DIR="$(mktemp -d)"
export SAMPLE_SCRIPT="${1:-$PWD/Resources/transcribe.py}"
if ! pgrep -x VoiceInbox >/dev/null; then
    export CHECK_HOTKEY=1
fi
cp Tests/sample.txt "$SAMPLE_DIR/original.txt"
say -v Yuna -o "$SAMPLE_DIR/sample.wav" --file-format=WAVE --data-format=LEI16@16000 -f Tests/sample.txt
./test.sh
