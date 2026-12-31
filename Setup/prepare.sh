#!/bin/sh
set -eu
cd "$(dirname "$0")"
# Korean when it is the first language of this Mac, otherwise English.
case "$(defaults read -g AppleLanguages 2>/dev/null | sed -n 2p | tr -d ' ",')" in
    ko | ko-*) korean=1 ;;
    *) korean= ;;
esac
text() {
    if [ -n "$korean" ]; then printf '%s\n' "$2"; else printf '%s\n' "$1"; fi
}
support="$HOME/Library/Application Support/VoiceInbox"
runtime="$support/runtime"
model="$support/model"
export UV_PYTHON_INSTALL_DIR="$support/python"
umask 077
mkdir -p "$support" "$model/alignment_tokenizer" "$model/vad"
text "Installing the programs for speech recognition." "음성 인식에 필요한 프로그램을 설치합니다."
# An interrupted run or a removed Python leaves a runtime that must be rebuilt.
if [ ! -f "$runtime/pyvenv.cfg" ] || ! "$runtime/bin/python" -I -c '' 2>/dev/null; then
    rm -rf "$runtime"
    if ! xcode-select -p >/dev/null 2>&1; then
        # uv runs install_name_tool, which would open Apple's developer tools prompt.
        shim="$(mktemp -d)"
        trap 'rm -rf "$shim"' EXIT
        ln -s /usr/bin/true "$shim/install_name_tool"
        PATH="$shim:$PATH"
    fi
    # Never probe system Python (it can ask for Xcode tools) or pick an Intel build under Rosetta.
    uv venv --managed-python --python cpython-3.12-macos-aarch64-none "$runtime"
fi
uv pip install --python "$runtime/bin/python" -r requirements.txt
asr="mlx-community/cohere-transcribe-2.0-8bit/resolve/062c60e1cbad7fdb2591235b569fb8ba6b709f8b"
vad="mlx-community/silero-vad/resolve/7bc17f22d3c0451bd3a6cd71e759b009271ff49a"
verify() {
    printf '%s  %s\n' "$1" "$2" | shasum -a 256 -c - >/dev/null
}
# Each attempt, and the next run of the installer, continues the file where the last one stopped.
download() {
    for pause in 0 2 5; do
        sleep "$pause"
        if curl -fL -# -C - --proto '=https' "$1" -o "$2"; then return; fi
    done
    return 1
}
text "Checking the speech recognition model. The first time downloads about 2.6 GB, so it takes a while." \
    "음성 인식 모델을 확인합니다. 처음에는 약 2.6 GB를 다운로드하므로 시간이 걸립니다."
while read -r checksum file; do
    target="$model/$file"
    if [ -f "$target" ] && verify "$checksum" "$target"; then
        continue
    fi
    case "$file" in
        vad/*) url="$vad/${file#vad/}" ;;
        *) url="$asr/$file" ;;
    esac
    download "https://huggingface.co/$url" "$target.part"
    if ! verify "$checksum" "$target.part"; then
        rm -f "$target.part"
        text "A downloaded model file is damaged: $file" "내려받은 모델 파일이 손상되었습니다: $file" >&2
        exit 1
    fi
    mv "$target.part" "$target"
done < model.sha256
