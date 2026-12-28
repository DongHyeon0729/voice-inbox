#!/bin/sh
set -eu
cd "$(dirname "$0")"
frameworks="$(xcode-select -p)/Library/Developer/Frameworks"
if [ -d "$frameworks/Testing.framework" ]; then
    set -- -Xswiftc -F -Xswiftc "$frameworks" \
        -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays \
        -Xlinker -F -Xlinker "$frameworks" -Xlinker -rpath -Xlinker "$frameworks" "$@"
fi
swift test "$@"
"$HOME/Library/Application Support/VoiceInbox/runtime/bin/python" -I -m unittest discover -s Tests -p 'test_*.py'
