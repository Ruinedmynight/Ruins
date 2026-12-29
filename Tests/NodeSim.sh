#!/bin/bash
set -eu
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
root="$1"
target="$root/NodeMobile.xcframework/ios-arm64_x86_64-simulator"
id=$(xcrun simctl list devices available -j | python3 -c 'import sys,json;print(next(d["udid"] for k,ds in json.load(sys.stdin)["devices"].items() if "iOS" in k for d in ds if d["name"].startswith("iPhone")))')
mkdir "$root/mock"
cp Tests/service.cjs "$root/mock/"
cat > "$root/main.c" <<'C'
#include <NodeMobile/NodeMobile.h>
int main(int argc,char **argv){return node_start(argc,argv);}
C
xcrun --sdk iphonesimulator clang -target "$(uname -m)-apple-ios16.0-simulator" -isysroot "$sdk" -F"$target" -framework NodeMobile -Wl,-rpath,"$target" "$root/main.c" -o "$root/host"
xcrun simctl boot "$id" || true
xcrun simctl bootstatus "$id" -b
mkdir "$root/inbox" "$root/second"
cp Tests/service.cjs "$root/second/"
for pair in "mock 53951 simulator-only" "second 53952 second-only"; do
  set -- $pair
  printf '{"directory":"%s","port":%s,"nonce":"%s"}' "$root/$1" "$2" "$3" > "$root/inbox/$2.json"
done
xcrun simctl spawn "$id" "$root/host" --no-experimental-fetch "$root/IslandNode.cjs" --profiles "$root/inbox" &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT
for i in {1..35};do if test -s "$root/mock/state" && test -s "$root/second/state"; then break; fi;sleep 1;done
cat "$root/mock/state" "$root/second/state"
grep -q "second-only ready" "$root/second/state"
grep -q 'simulator-only ready' "$root/mock/state"
url=http://127.0.0.1:53951
test "$(curl -s -o /dev/null -w '%{http_code}' "$url/config")" = 403
curl -sf -H 'X-Ruins-Session: simulator-only' "$url/config" | grep 'spider/mock'
curl -sf -X POST -H 'X-Ruins-Session: simulator-only' "$url/spider/mock/3/search" | grep 'Island'
cp "$root/artdir/isle0.mp4" "$root/mock/clip.mp4"
xcrun --sdk iphonesimulator swiftc -parse-as-library -target "$(uname -m)-apple-ios16.0-simulator" -sdk "$sdk" Tests/FrameCheck.swift -o "$root/framecheck"
xcrun simctl spawn "$id" "$root/framecheck" "$root/received.mp4"
curl -sf -H 'X-Ruins-Session: simulator-only' "$url/ruins/status" | grep '"configured":1'
test "$(curl -s -o /dev/null -w '%{http_code}' "$url/ruins/status")" = 403
touch "$root/mock/stop"
sleep 4
grep -q stopped "$root/mock/state"
curl -sf -H "X-Ruins-Session: second-only" http://127.0.0.1:53952/config | grep spider/mock
echo "PASS: two NodeMobile workers and independent stop"
