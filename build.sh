#!/bin/bash
# ./build.sh        build/Ask All.app
# ./build.sh dmg    설치 파일 dist/AskAll.dmg 까지. 이름은 늘 같다: 홈페이지가 releases/latest/download/AskAll.dmg 를 가리킨다
#
# 다른 Mac에 나눠 주려면 Apple의 확인(공증)을 받아야 한다. 받지 않으면 받는 쪽 Mac이 열지 않는다.
#   SIGN_ID="Developer ID Application: 이름 (팀)" NOTARY=프로필 ./build.sh dmg
#   SIGN_ID  서명할 인증서. 없으면 이 Mac에서만 쓰는 서명을 한다
#   NOTARY   xcrun notarytool store-credentials 로 저장해 둔 프로필. 있으면 앱과 dmg를 Apple에 보내 확인을 받는다
set -euo pipefail
cd "$(dirname "$0")"
APP="build/Ask All.app"
NEW="build/new/Ask All.app"
SIGN=(--force --sign "${SIGN_ID:--}"); [ -z "${SIGN_ID:-}" ] || SIGN+=(--timestamp)
[ -z "${NOTARY:-}" ] || [ -n "${SIGN_ID:-}" ] || { echo "NOTARY를 쓰려면 SIGN_ID도 필요합니다"; exit 1; }

# 앱이 켜져 있어도 안전하도록 새로 만든 뒤 통째로 바꾼다. 켜져 있던 앱은 다시 열면 새 버전이 된다.
rm -rf build/new && mkdir -p "$NEW/Contents/MacOS" "$NEW/Contents/Resources"
swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macos14.0 -o "$NEW/Contents/MacOS/AskAll" Sources/*.swift
cp Info.plist "$NEW/Contents/Info.plist"
cp Design/AppIcon.icns Resources/* "$NEW/Contents/Resources/"
codesign "${SIGN[@]}" --options runtime --entitlements AskAll.entitlements "$NEW"
codesign --verify --strict "$NEW"
rm -rf "$APP" && mv "$NEW" "$APP" && rmdir build/new
echo "✓ $APP"
[ "${1:-}" = dmg ] || exit 0

DMG="dist/AskAll.dmg"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
notarize() { xcrun notarytool submit "$1" --keychain-profile "$NOTARY" --wait && xcrun stapler staple "$2"; }          # 보낼 파일, 확인 표시를 붙일 것
if [ -n "${NOTARY:-}" ]; then          # 앱에도 붙여 두면 인터넷이 없는 곳에서 처음 열어도 열린다
  ditto -c -k --keepParent "$APP" "$TMP/app.zip"
  notarize "$TMP/app.zip" "$APP"
fi
mkdir -p dist "$TMP/dmg"
ditto "$APP" "$TMP/dmg/Ask All.app" && ln -s /Applications "$TMP/dmg/Applications"
hdiutil create -quiet -ov -volname "Ask All" -srcfolder "$TMP/dmg" -fs HFS+ -format UDZO "$DMG"
codesign "${SIGN[@]}" "$DMG"
[ -z "${NOTARY:-}" ] || notarize "$DMG" "$DMG"
echo "✓ $DMG"
