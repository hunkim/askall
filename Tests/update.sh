#!/bin/bash
# 자동 업데이트 시험. 고쳤거나 서명한 사람이 다른 설치 파일은 거절하고, 제대로 된 것으로는 바꾸는지 본다. 만든 앱(build/)과 설치된 앱은 건드리지 않는다.
#   SIGN_ID="Developer ID Application: 이름 (팀)" ./Tests/update.sh
# 공증은 배포할 때만 받으므로 그 확인은 건너뛴다. 건너뛰지 않으면 거절하는지는 여기서 본다.
set -uo pipefail
cd "$(dirname "$0")/.."
: "${SIGN_ID:?개발자 인증서의 이름이 필요합니다}"
OUT=$(mktemp -d "${TMPDIR:-/tmp}/askall-update.XXXX"); trap 'kill $(jobs -p) 2>/dev/null; rm -rf "$OUT"' EXIT; mkdir "$OUT/www" "$OUT/home"
swiftc -D STRESS -swift-version 5 -parse-as-library -target arm64-apple-macos14.0 -o "$OUT/stress" Sources/*.swift Tests/*.swift || exit 1

app() {   # 폴더 버전 [서명] [식별자] [필요한 macOS]
  local A="$OUT/$1/Ask All.app"; mkdir -p "$A/Contents/MacOS"; cp "$OUT/stress" "$A/Contents/MacOS/AskAll"; cp Info.plist "$A/Contents/"
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $2" -c "Set :CFBundleIdentifier ${4:-com.hunkim.askall.test}" -c "Set :LSMinimumSystemVersion ${5:-14.0}" "$A/Contents/Info.plist"
  codesign --force --options runtime --sign "${3:-$SIGN_ID}" "$A" 2>/dev/null
}
feed() { echo "{\"tag_name\": \"v$2\", \"body\": \"- **시험** 배포\\n\\nSHA-256\", \"assets\": [{\"name\": \"AskAll.dmg\", \"size\": 1, \"browser_download_url\": \"$URL/${3:-$1}.dmg\"}]}" > "$OUT/www/$1.json"; }          # 이름, 안내하는 버전, [설치 파일]
dmg() {   # 한꺼번에 만들어도 서로 걸리지 않게, 디스크를 열지 않는 방법으로 만든다
  hdiutil makehybrid -quiet -hfs -hfs-volume-name "Ask All" -o "$OUT/$1.raw.dmg" "$OUT/$1" && hdiutil convert -quiet -format UDZO -o "$OUT/www/$1.dmg" "$OUT/$1.raw.dmg"
  [ "$1" = bare ] || codesign --force --sign "$SIGN_ID" "$OUT/www/$1.dmg" 2>/dev/null; feed "$1" 0.9.2
}

opened() { hdiutil info | grep 'image-path.*CFNetworkDownload' | sort; }          # 앱이 내려받아 연 것만 본다. 그사이 다른 일이 연 설치 파일은 상관없다
BEFORE=$(opened)
python3 -u -m http.server 0 --bind 127.0.0.1 --directory "$OUT/www" > "$OUT/server.txt" 2>/dev/null &
for _ in {1..100}; do URL=$(sed -nE 's/.*\((http:[^)]*)\/\).*/\1/p' "$OUT/server.txt"); [ -z "$URL" ] || break; sleep 0.05; done
app now 0.9.1 & { app good 0.9.2; dmg good; } & { app bare 0.9.2; dmg bare; } & { app older 0.9.0; dmg older; } & { app adhoc 0.9.2 -; dmg adhoc; } &
{ app broken 0.9.2; echo x >> "$OUT/broken/Ask All.app/Contents/Info.plist"; dmg broken; } & { app other 0.9.2 "$SIGN_ID" com.hunkim.askall.other; dmg other; } & { app future 0.9.2 "$SIGN_ID" com.hunkim.askall.test 99.0; dmg future; } &
feed missing 0.9.2; feed same 0.9.1 good; feed newer 0.9.9 good; wait $(jobs -p | tail -n +2)

UPDATE_FEED="$URL" STRESS_UNNOTARIZED=1 CFFIXED_USER_HOME="$OUT/home" perl -e 'alarm 100; exec @ARGV' "$OUT/now/Ask All.app/Contents/MacOS/AskAll" --check update; BAD=$?
codesign --verify --deep "$OUT/now/Ask All.app" && echo "  ✓ 바꾼 앱의 서명이 온전하다" || { echo "  ✗ 바꾼 앱의 서명이 온전하지 않다"; BAD=1; }
[ "$BEFORE" = "$(opened)" ] && echo "  ✓ 연 설치 파일을 모두 닫았다" || { echo "  ✗ 열린 설치 파일이 남았다"; BAD=1; }
exit $BAD
