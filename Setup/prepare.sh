#!/bin/sh
set -eu
cd "$(dirname "$0")"
support="$HOME/Library/Application Support/VoiceInbox"
runtime="$support/runtime"
model="$support/model"
if [ "$(uname -m)" != arm64 ]; then
    echo "VoiceInbox needs an Apple Silicon Mac." >&2
    exit 1
fi
umask 077
mkdir -p "$support" "$model/alignment_tokenizer" "$model/vad"
if [ ! -x "$runtime/bin/python" ]; then
    uv venv --python 3.12 "$runtime"
fi
uv pip install --python "$runtime/bin/python" -r requirements.txt
asr="mlx-community/cohere-transcribe-2.0-8bit/resolve/062c60e1cbad7fdb2591235b569fb8ba6b709f8b"
vad="mlx-community/silero-vad/resolve/7bc17f22d3c0451bd3a6cd71e759b009271ff49a"
verify() {
    printf '%s  %s\n' "$1" "$2" | shasum -a 256 -c - >/dev/null
}
while read -r checksum file; do
    target="$model/$file"
    if [ -f "$target" ] && verify "$checksum" "$target"; then
        continue
    fi
    case "$file" in
        vad/*) url="$vad/${file#vad/}" ;;
        *) url="$asr/$file" ;;
    esac
    curl -fL --retry 3 --proto '=https' "https://huggingface.co/$url" -o "$target.part"
    verify "$checksum" "$target.part"
    mv "$target.part" "$target"
done < model.sha256
