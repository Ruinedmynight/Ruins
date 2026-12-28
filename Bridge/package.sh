#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/classes" "$work/bridge/plugins" dist
javac --release 17 -encoding UTF-8 -d "$work/classes" Bridge/RuinsBridge.java
jar --create --file "$work/bridge/RuinsBridge.jar" --main-class RuinsBridge -C "$work/classes" .
javac --release 17 -encoding UTF-8 -d "$work/classes" Bridge/Island.java
jar --create --file "$work/bridge/plugins/island.jar" -C "$work/classes" Island.class
cp Bridge/{Start.cmd,sample.js,plugins.properties,使用说明.txt} "$work/bridge/"
cp "$1" "$work/bridge/sunset.mp4"
(cd "$work/bridge" && zip -qr ../Ruins-Bridge.zip .)
mv "$work/Ruins-Bridge.zip" dist/
