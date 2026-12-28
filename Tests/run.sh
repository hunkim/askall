#!/bin/bash
# 자동 시험을 모두 돌린다. 로그인도 인터넷도 필요 없고, 앱(build/)과 진짜 프로그램은 건드리지 않는다.
#   ./Tests/run.sh [부분 ...]       부분: unit hermes solar freebuff freebuff-view freebuff-front freebuff-blocked freebuff-released daum daum-login daum-blocked daum-files install files app rest buddy
set -uo pipefail
cd "$(dirname "$0")/.."
PARTS=("$@"); [ ${#PARTS[@]} -gt 0 ] || PARTS=(unit hermes solar freebuff freebuff-view freebuff-front freebuff-blocked freebuff-released daum daum-login daum-blocked daum-files install files app rest buddy)
OUT=$(mktemp -d "${TMPDIR:-/tmp}/askall-test.XXXX"); trap 'kill $(jobs -p) 2>/dev/null; rm -rf "$OUT"' EXIT
swiftc -O -D STRESS -swift-version 5 -parse-as-library -target arm64-apple-macos14.0 -o "$OUT/stress" Sources/*.swift Tests/*.swift || exit 1
F="$PWD/Tests/fake"
export STRESS_RESOURCES="$PWD/Resources" STRESS_SOLAR="$F/solar" STRESS_HERMES="$F/hermes" STRESS_FREEBUFF="$F/freebuff" STRESS_NOKEY=1 STRESS_PATIENCE=0.05 PYTHONDONTWRITEBYTECODE=1

home() { export CFFIXED_USER_HOME="$OUT/$1/home"; mkdir -p "$CFFIXED_USER_HOME/.upstage"; echo UPSTAGE_API_KEY=fake > "$CFFIXED_USER_HOME/.upstage/credentials"; }          # 앱의 설정과 웹 기록은 여기에 생긴다
one() {   # 부분마다 홈 폴더와 가짜 Daum을 따로 쓴다
  export FAKE_DIR="$OUT/$1" STRESS_DIR="$OUT/$1/work" STRESS_MANICODE="$OUT/$1/manicode" STRESS_ONLY=none; mkdir -p "$STRESS_DIR"; home "$1"; local from=$SECONDS
  if [[ "$1" = daum* || "$1" = install || "$1" = files || "$1" = app || "$1" = buddy ]]; then
    "$F/daum" & export FAKE_DAUM_PID=$!; disown; while [ ! -s "$FAKE_DIR/daum.url" ]; do sleep 0.05; done; export STRESS_DAUM="$(cat "$FAKE_DIR/daum.url")"
    [[ "$1" = daum* ]] || STRESS_ONLY=daum,freebuff
  elif [ "$1" = rest ]; then STRESS_ONLY=freebuff; fi
  perl -e "alarm 100; exec @ARGV" "$OUT/stress" --check "$1" > "$OUT/$1.txt" 2> "$OUT/$1.err"; echo $? > "$OUT/$1.code"; echo " $((SECONDS - from))초" > "$OUT/$1.sec"
  [ -z "${FAKE_DAUM_PID:-}" ] || kill "$FAKE_DAUM_PID" 2>/dev/null
}
killed() {   # 앱이 강제로 꺼져도 켠 프로그램이 남지 않는다
  export FAKE_DIR="$OUT/killed" STRESS_DIR="$OUT/killed/work" STRESS_MANICODE="$OUT/killed/manicode" STRESS_ONLY=freebuff; mkdir -p "$STRESS_DIR"; home killed; touch "$FAKE_DIR/login"
  "$OUT/stress" --check hold 2>/dev/null & P=$!
  for _ in {1..100}; do [ "$(cat "$FAKE_DIR"/{solar,server,hermes,freebuff}.log 2>/dev/null | grep -c '"start"')" -ge 4 ] && break; sleep 0.1; done
  PIDS=$(cat "$FAKE_DIR"/*.log | sed -nE 's/.*"start": ([0-9]+).*/\1/p'); sleep 0.5; kill -9 $P; wait $P 2>/dev/null; sleep 1.5
  LEFT=$(for p in $PIDS; do kill -0 "$p" 2>/dev/null && ps -o pid=,command= -p "$p"; done)
  if [ "$(echo "$PIDS" | wc -w)" -ge 4 ] && [ -z "$LEFT" ]; then echo "  ✓ 앱이 강제로 꺼져도 켠 프로그램이 남지 않는다"; echo 0 > "$OUT/killed.code"
  else echo "  ✗ 앱이 강제로 꺼지면 프로그램이 남는다  ← 켠 것 $PIDS / 남은 것 $LEFT"; echo 1 > "$OUT/killed.code"; fi > "$OUT/killed.txt"
}
for p in "${PARTS[@]}"; do one "$p" & done
[ $# -gt 0 ] || { PARTS+=(killed); killed & }
wait
BAD=0
for p in "${PARTS[@]}"; do
  echo "[$p]$(cat "$OUT/$p.sec" 2>/dev/null)"; cat "$OUT/$p.txt"
  if [ "$(cat "$OUT/$p.code" 2>/dev/null)" != 0 ]; then BAD=1; grep -q ✗ "$OUT/$p.txt" || { echo "  ✗ 시험이 끝까지 돌지 못함"; tail -3 "$OUT/$p.err"; }; fi
done
echo; echo "통과 $(cat "$OUT"/*.txt | grep -c '^  ✓'), 실패 $(cat "$OUT"/*.txt | grep -c '^  ✗')"
exit $BAD
