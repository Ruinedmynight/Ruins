#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
xcodebuild -version
javac --release 17 -encoding UTF-8 -d "$tmp" Tests/Guide.java
jar cf "$tmp/guide.jar" -C "$tmp" Guide.class
swiftc -parse-as-library Tests/WebKitSmoke.swift -o "$tmp/webcheck"
"$tmp/webcheck" "$tmp/guide.jar"
swiftc Ruins/ManualSource.swift Ruins/IslandNode.swift Ruins/Library.swift Ruins/Remote.swift Ruins/Share.swift Ruins/Tracks.swift Ruins/Resolvers.swift Ruins/Box.swift Ruins/SubtitleSearch.swift Tests/main.swift -o "$tmp/check"
"$tmp/check"

curl -fLsS --retry 3 https://github.com/nodejs-mobile/nodejs-mobile/releases/download/v18.20.4/nodejs-mobile-v18.20.4-ios.zip -o "$tmp/node.zip"
echo "8c5ca3a0d1e38de7f182a5642593e82593b820efd375a14b3ecafc4bcfee620e  $tmp/node.zip" | shasum -a 256 -c -
unzip -q "$tmp/node.zip" 'NodeMobile.xcframework/*' -d "$tmp"
nodeDir="$tmp/NodeMobile.xcframework/ios-arm64"
cp Runtime/IslandNode.cjs Runtime/fetch/package*.json "$tmp/"
(cd "$tmp" && npm ci --ignore-scripts --no-audit --no-fund)
mkdir "$tmp/artdir"
swiftc -O Art.swift -o "$tmp/art"
"$tmp/art" "$tmp/artdir"
bash Tests/NodeSim.sh "$tmp" &
simPid=$!
xcodebuild -project Ruins.xcodeproj -scheme Ruins -configuration Release -destination "generic/platform=iOS" \
  -derivedDataPath "$tmp/dd" NODE_DIR="$nodeDir" \
  -sdk iphoneos ONLY_ACTIVE_ARCH=NO ARCHS=arm64 \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  build
wait "$simPid"
products="$tmp/dd/Build/Products/Release-iphoneos"
app="$products/Ruins.app"
mkdir -p "$app/Frameworks"
if [[ ! -d "$app/Frameworks/AMSMB2.framework" ]]; then
  smb=$(find "$products" -type d -name AMSMB2.framework ! -path "*.app/*" | head -1)
  ditto "$smb" "$app/Frameworks/AMSMB2.framework"
fi
xcrun lipo "$app/Frameworks/AMSMB2.framework/AMSMB2" -verify_arch arm64
if codesign -d "$app/Frameworks/AMSMB2.framework/AMSMB2" 2>/dev/null; then exit 1; fi
otool -L "$app/Ruins" | grep 'AMSMB2.framework/AMSMB2'
plutil -insert NSAppTransportSecurity -json '{"NSAllowsLocalNetworking":true,"NSExceptionDomains":{"upload.baicanuc.cn":{"NSExceptionAllowsInsecureHTTPLoads":true}}}' "$app/Info.plist"
if otool -L "$app/Ruins" | grep -qi videolan; then exit 1; fi
strings "$app/Ruins" > "$tmp/binary.txt"
grep -q 'gpu-context' "$tmp/binary.txt"
echo "PASS: mpv rendering configuration embedded"
ditto "$nodeDir/NodeMobile.framework" "$app/Frameworks/NodeMobile.framework"
nodelib="$app/Frameworks/NodeMobile.framework/NodeMobile"
chmod 755 "$nodelib"
if codesign -d "$nodelib" 2>/dev/null; then codesign --remove-signature "$nodelib"; fi
xcrun lipo "$nodelib" -verify_arch arm64
otool -L "$app/Ruins" | grep 'NodeMobile.framework/NodeMobile'
curl -fsSL --retry 3 https://raw.githubusercontent.com/nodejs-mobile/nodejs-mobile/v18.20.4/LICENSE -o "$app/Node-License.txt"
echo "66233b87054d6bca9b0c2f23b027bb2caf1ebd961a6f981616d098dade33af34  $app/Node-License.txt" | shasum -a 256 -c -
ditto "$tmp/node_modules" "$app/node_modules"
cp Runtime/IslandNode.cjs Runtime/Spider.js Runtime/Page.js "$app/"
cp LGPL-2.1.txt "$app/MPV-License.txt"
plutil -insert UIBackgroundModes -json '["audio"]' "$app/Info.plist"
plutil -insert NSLocalNetworkUsageDescription -string '用于访问您添加的局域网媒体服务器。' "$app/Info.plist"
cp "$tmp"/artdir/Ruins*.png "$app/"
if find "$app" -iname "*.mp4" | grep -q .; then echo "Unexpected bundled video"; exit 1; fi
mv "$app/Ruins120.png" "$app/Icon60@2x.png"
mv "$app/Ruins180.png" "$app/Icon60@3x.png"
mv "$app/Ruins152.png" "$app/Icon76@2x~ipad.png"
mv "$app/Ruins167.png" "$app/Icon83.5@2x~ipad.png"
plutil -insert CFBundleIcons -json '{"CFBundlePrimaryIcon":{"CFBundleIconFiles":["Icon60"]}}' "$app/Info.plist"
plutil -insert 'CFBundleIcons~ipad' -json '{"CFBundlePrimaryIcon":{"CFBundleIconFiles":["Icon60","Icon76","Icon83.5"]}}' "$app/Info.plist"
test -x "$app/Ruins"
plutil -lint "$app/Info.plist"
test "$(plutil -extract CFBundleSupportedPlatforms.0 raw "$app/Info.plist")" = iPhoneOS
xcrun lipo "$app/Ruins" -verify_arch arm64
test ! -e "$app/embedded.mobileprovision"
test ! -e "$app/_CodeSignature"
if codesign -d "$app/Ruins" 2>/dev/null; then
  echo 'Unexpected signature' >&2
  exit 1
fi
mkdir -p "$tmp/Payload" dist
ditto "$app" "$tmp/Payload/Ruins.app"
(cd "$tmp" && zip -qry Ruins-nosign.ipa Payload)
unzip -tq "$tmp/Ruins-nosign.ipa"
mv "$tmp/Ruins-nosign.ipa" dist/
shasum -a 256 dist/Ruins-nosign.ipa

bash Bridge/package.sh "$tmp/artdir/isle0.mp4"
bash Tests/Preview.sh "$tmp" || echo "::warning::Simulator preview unavailable"
