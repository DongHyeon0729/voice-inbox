#!/bin/sh
# Usage: install.sh [path/to/VoiceInbox.tar.gz]
set -eu

minimum_macos=15
release=https://github.com/DongHyeon0729/voice-inbox/releases/latest/download/VoiceInbox.tar.gz
uv_installer=https://astral.sh/uv/0.14.0/install.sh

fail() {
    echo "$1" >&2
    exit 1
}

fetch() {
    curl -fL --proto '=https' "$@"
}

cleanup() {
    status=$?
    if [ -d "$stage/previous.app" ] && [ ! -e "$app" ]; then
        mv "$stage/previous.app" "$app" || fail "이전 앱은 $stage/previous.app 에 있습니다."
    fi
    rm -rf "$stage"
    if [ "$status" != 0 ]; then
        echo "설치를 마치지 못했습니다. 같은 명령을 다시 실행하고, 계속 실패하면 위에 표시된 내용을 https://github.com/DongHyeon0729/voice-inbox/issues 에 남겨 주세요." >&2
    fi
}

require_closed() {
    if pgrep -x VoiceInbox >/dev/null; then
        fail "말메모가 실행 중입니다. 메뉴 막대에서 말메모를 종료한 뒤 다시 실행하세요."
    fi
}

main() {
    applications="${VOICE_INBOX_APPLICATIONS:-/Applications}"
    if [ ! -w "$applications" ]; then
        applications="$HOME/Applications"
        mkdir -p "$applications"
    fi
    app="$applications/말메모.app"

    # uname -m reports x86_64 under Rosetta.
    if [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" != 1 ]; then
        fail "말메모는 Apple Silicon Mac에서만 사용할 수 있습니다."
    fi
    version="$(sw_vers -productVersion)"
    if [ "${version%%.*}" -lt "$minimum_macos" ]; then
        fail "macOS $minimum_macos 이상이 필요합니다. 현재 버전은 $version 입니다. macOS를 업데이트한 뒤 다시 실행하세요."
    fi
    require_closed
    if [ -e "$app" ] && [ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist" 2>/dev/null)" != com.eastchord.VoiceInbox ]; then
        fail "$app 위치에 다른 앱이 있어 설치를 중단했습니다."
    fi

    stage="$(mktemp -d)"
    trap cleanup EXIT
    trap 'exit 1' HUP INT TERM

    if [ $# -gt 0 ]; then
        echo "말메모 앱 파일을 확인합니다."
        archive="$1"
    else
        echo "말메모 앱을 다운로드합니다."
        archive="$stage/VoiceInbox.tar.gz"
        fetch -# "$release" -o "$archive"
    fi
    mkdir "$stage/release"
    tar -xzf "$archive" -C "$stage/release"
    bundle="$stage/release/말메모.app"
    codesign --verify --strict "$bundle"

    echo "설치 도구(uv)를 임시 폴더에 다운로드합니다."
    fetch -sS "$uv_installer" -o "$stage/uv-install.sh"
    UV_UNMANAGED_INSTALL="$stage/uv" sh "$stage/uv-install.sh" --quiet
    PATH="$stage/uv:$PATH"
    export UV_CACHE_DIR="$stage/uv-cache"
    "$stage/release/Setup/prepare.sh"

    echo "말메모를 $applications 폴더에 설치합니다."
    require_closed
    if [ -d "$app" ]; then
        mv "$app" "$stage/previous.app"
    fi
    mv "$bundle" "$app"
    rm -rf "$stage/previous.app"

    echo
    echo "설치를 마쳤습니다: $app"
    open "$app" || echo "응용 프로그램 폴더에서 말메모를 직접 여세요."
    echo "1. 화면 위 메뉴 막대에 파형 아이콘이 나타납니다."
    echo "2. Control + Option + R을 누르면 녹음을 시작하고, 다시 누르면 마칩니다."
    echo "3. 처음 녹음할 때는 마이크 사용을 허용하세요."
}

main "$@"
