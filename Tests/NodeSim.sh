#!/bin/bash
set -eu
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
root="$1"
id=$(xcrun simctl list devices available -j | python3 -c 'import sys,json;print(next(d["udid"] for k,ds in json.load(sys.stdin)["devices"].items() if "iOS" in k for d in ds if d["name"].startswith("iPhone")))')
mkdir "$root/mock"
xcrun simctl boot "$id" || true
xcrun simctl bootstatus "$id" -b
cp "$root/artdir/isle0.mp4" "$root/mock/clip.mp4"
HOST=127.0.0.1 PORT=53951 NODE_PATH="$root/mock" node -e "require('./Tests/service.cjs').start()" &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT
curl --retry 6 --retry-connrefused --retry-delay 1 -fsS http://127.0.0.1:53951/config | grep spider/mock
xcrun --sdk iphonesimulator swiftc -parse-as-library -target "$(uname -m)-apple-ios16.0-simulator" -sdk "$sdk" Tests/FrameCheck.swift -o "$root/framecheck"
xcrun simctl spawn "$id" "$root/framecheck" "$root/received.mp4"
