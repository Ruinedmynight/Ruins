#!/bin/bash
set -euo pipefail
tmp="$1"
id=$(xcrun simctl list devices booted -j | python3 -c 'import json,sys;print(next(d["udid"] for ds in json.load(sys.stdin)["devices"].values() for d in ds if d["name"].startswith("iPhone")))')
node="$tmp/NodeMobile.xcframework/ios-arm64_x86_64-simulator"

xcodebuild -quiet -project Ruins.xcodeproj -scheme Ruins -configuration Debug -destination "platform=iOS Simulator,id=$id" -derivedDataPath "$tmp/dd" NODE_DIR="$node" -sdk iphonesimulator SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO build
products="$tmp/dd/Build/Products/Debug-iphonesimulator"
app="$products/Ruins.app"
mkdir -p "$app/Frameworks" dist/screens
for f in "$node/NodeMobile.framework" "$products/AMSMB2.framework";do
  if test -d "$f";then ditto "$f" "$app/Frameworks/$(basename "$f")";fi
done
cp "$tmp"/artdir/Ruins*.png "$app/"

ditto "$tmp/node_modules" "$app/node_modules"
cp Runtime/IslandNode.cjs Runtime/Spider.js Runtime/Page.js "$app/"
plutil -insert NSAppTransportSecurity -json '{"NSAllowsLocalNetworking":true}' "$app/Info.plist"
codesign --force --deep --sign - "$app"
xcrun simctl install "$id" "$app"
xcrun simctl ui "$id" appearance dark
for n in 1 0 2 3 4;do
  SIMCTL_CHILD_RUINS_PREVIEW="$n" xcrun simctl launch --terminate-running-process "$id" com.d2epsl2ep.ruins -AppleLanguages '(zh-Hans)' -AppleLocale zh_CN
  sleep 4
  xcrun simctl io "$id" screenshot "$tmp/screen.png"
  sips -Z 1024 "$tmp/screen.png" --out "dist/screens/$n.png" >/dev/null
  xcrun simctl terminate "$id" com.d2epsl2ep.ruins
done
