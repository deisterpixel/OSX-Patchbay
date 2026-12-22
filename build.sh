#!/bin/bash
# Builds "build/OSX Patchbay.app". "./build.sh run" also starts it,
# "./build.sh install" moves it to the Applications folder and starts it there.
set -euo pipefail
cd "$(dirname "$0")"
unset SDKROOT
export DEVELOPER_DIR="${DEVELOPER_DIR:-$(xcode-select -p)}"
swift build -c release
APP="build/OSX Patchbay.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/OSXPatchbay "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
# A stable signature lets macOS keep the audio permission across rebuilds.
ID="${SIGN_ID:-$(security find-identity -v -p codesigning | awk '/[0-9]+\)/{print $2; exit}')}"
cp -R Resources/AppIcon.icns Resources/*.lproj "$APP/Contents/Resources/"
DRIVER="$APP/Contents/Resources/OSX Patchbay.driver"
mkdir -p "$DRIVER/Contents/MacOS"
cp Driver/Info.plist "$DRIVER/Contents/"
xcrun clang -O2 -Wall -bundle -fvisibility=hidden -arch arm64 -arch x86_64 -mmacosx-version-min=14.4 \
    -o "$DRIVER/Contents/MacOS/OSXPatchbay" Driver/PatchbayDriver.c -framework CoreFoundation -framework CoreAudio
codesign --force --sign "${ID:--}" "$DRIVER"
codesign --force --sign "${ID:--}" "$APP"
echo "Done: $APP"
quit() {   # quits a running version cleanly, so recordings are saved
    pkill -x OSXPatchbay || return 0
    for _ in $(seq 50); do pgrep -x OSXPatchbay >/dev/null || return 0; sleep 0.1; done
    echo "The running app does not quit." >&2; exit 1
}
case "${1:-}" in
    run) quit; open "$APP" ;;
    install)
        quit
        rm -rf "/Applications/OSX Patchbay.app"
        mv "$APP" /Applications/
        echo "Installed: /Applications/OSX Patchbay.app"
        open "/Applications/OSX Patchbay.app" ;;
esac
