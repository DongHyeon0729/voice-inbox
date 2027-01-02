#!/bin/sh
# Usage: install.sh [path/to/VoiceInbox.tar.gz]
set -eu

minimum_macos=15
release=https://github.com/DongHyeon0729/voice-inbox/releases/latest/download/VoiceInbox.tar.gz
uv_installer=https://astral.sh/uv/0.14.0/install.sh

# Korean when it is the first language of this Mac, otherwise English.
case "$(defaults read -g AppleLanguages 2>/dev/null | sed -n 2p | tr -d ' ",')" in
    ko | ko-*) korean=1 ;;
    *) korean= ;;
esac
text() {
    if [ -n "$korean" ]; then printf '%s\n' "$2"; else printf '%s\n' "$1"; fi
}

fail() {
    echo "$1" >&2
    exit 1
}

fetch() {
    curl -fL --proto '=https' "$@"
}

# Puts back an app that was moved away, unless the new one took its place.
restore() {
    if [ -z "$installed" ] && [ -d "$1" ] && [ ! -e "$2" ]; then
        mv "$1" "$2" || fail "$(text "The previous app is at $1" "이전 앱은 $1 에 있습니다.")"
    fi
}

cleanup() {
    status=$?
    restore "$stage/previous.app" "$app"
    restore "$stage/previous-korean.app" "$old_app"
    rm -rf "$stage"
    if [ "$status" != 0 ]; then
        text "Installation did not finish. Run the same command again. If it keeps failing, report the messages above at https://github.com/DongHyeon0729/voice-inbox/issues" \
            "설치를 마치지 못했습니다. 같은 명령을 다시 실행하고, 계속 실패하면 위에 표시된 내용을 https://github.com/DongHyeon0729/voice-inbox/issues 에 남겨 주세요." >&2
    fi
}

require_closed() {
    if pgrep -x VoiceInbox >/dev/null; then
        fail "$(text "Voice Inbox is running. Quit it from the menu bar, then run this again." \
            "Voice Inbox가 실행 중입니다. 메뉴 막대에서 앱을 종료한 뒤 다시 실행하세요.")"
    fi
}

main() {
    applications="${VOICE_INBOX_APPLICATIONS:-/Applications}"
    if [ ! -w "$applications" ]; then
        applications="$HOME/Applications"
        mkdir -p "$applications"
    fi
    app="$applications/Voice Inbox.app"
    # Version 1.0 installed the same app under this name.
    old_app="$applications/말메모.app"

    # uname -m reports x86_64 under Rosetta.
    if [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" != 1 ]; then
        fail "$(text "Voice Inbox runs only on Apple Silicon Macs." "Voice Inbox는 Apple Silicon Mac에서만 사용할 수 있습니다.")"
    fi
    version="$(sw_vers -productVersion)"
    if [ "${version%%.*}" -lt "$minimum_macos" ]; then
        fail "$(text "macOS $minimum_macos or later is required. This Mac has $version. Update macOS, then run this again." \
            "macOS $minimum_macos 이상이 필요합니다. 현재 버전은 $version 입니다. macOS를 업데이트한 뒤 다시 실행하세요.")"
    fi
    require_closed
    from_first_version=
    for existing in "$app" "$old_app"; do
        [ -e "$existing" ] || continue
        if [ "$(plutil -extract CFBundleIdentifier raw "$existing/Contents/Info.plist" 2>/dev/null)" != com.eastchord.VoiceInbox ]; then
            fail "$(text "Stopped, because another app is at $existing." "$existing 위치에 다른 앱이 있어 설치를 중단했습니다.")"
        fi
        if [ "$(plutil -extract CFBundleShortVersionString raw "$existing/Contents/Info.plist")" = 1.0 ]; then
            from_first_version=1
        fi
    done

    stage="$(mktemp -d)"
    installed=
    trap cleanup EXIT
    trap 'exit 1' HUP INT TERM

    if [ $# -gt 0 ]; then
        text "Checking the Voice Inbox app file." "Voice Inbox 앱 파일을 확인합니다."
        archive="$1"
    else
        text "Downloading Voice Inbox." "Voice Inbox를 다운로드합니다."
        archive="$stage/VoiceInbox.tar.gz"
        fetch -# "$release" -o "$archive"
    fi
    mkdir "$stage/release"
    tar -xzf "$archive" -C "$stage/release"
    # The archive of version 1.0 holds the app under its Korean name.
    set -- "$stage/release"/*.app
    if [ $# != 1 ] || [ ! -d "$1" ]; then
        fail "$(text "The archive does not hold the app." "압축 파일에 앱이 없습니다.")"
    fi
    bundle="$1"
    codesign --verify --strict "$bundle"

    text "Downloading the installation tool (uv) to a temporary folder." "설치 도구(uv)를 임시 폴더에 다운로드합니다."
    fetch -sS "$uv_installer" -o "$stage/uv-install.sh"
    UV_UNMANAGED_INSTALL="$stage/uv" sh "$stage/uv-install.sh" --quiet
    PATH="$stage/uv:$PATH"
    export UV_CACHE_DIR="$stage/uv-cache"
    "$stage/release/Setup/prepare.sh"

    text "Installing Voice Inbox in $applications." "Voice Inbox를 $applications 폴더에 설치합니다."
    require_closed
    if [ -d "$app" ]; then
        mv "$app" "$stage/previous.app"
    fi
    if [ -d "$old_app" ]; then
        mv "$old_app" "$stage/previous-korean.app"
    fi
    mv "$bundle" "$app"
    installed=1
    # Version 1.0 understood only Korean, whatever the language of the Mac.
    if [ -n "$from_first_version" ] && ! defaults read com.eastchord.VoiceInbox language >/dev/null 2>&1; then
        defaults write com.eastchord.VoiceInbox language ko
    fi

    echo
    text "Installed: $app" "설치를 마쳤습니다: $app"
    open "$app" || text "Open Voice Inbox from the Applications folder." "응용 프로그램 폴더에서 Voice Inbox를 직접 여세요."
    text "1. A waveform icon appears in the menu bar at the top of the screen." "1. 화면 위 메뉴 막대에 파형 아이콘이 나타납니다."
    text "2. Press Control + Option + R to start recording, and press it again to stop." "2. Control + Option + R을 누르면 녹음을 시작하고, 다시 누르면 마칩니다."
    text "3. Allow microphone access the first time you record." "3. 처음 녹음할 때는 마이크 사용을 허용하세요."
    text "4. To speak a language other than the one of your Mac, choose it in the menu under Spoken Language." \
        "4. Mac의 언어와 다른 언어로 말하려면 메뉴의 '말하는 언어'에서 선택하세요."
}

main "$@"
