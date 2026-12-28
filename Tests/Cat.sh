#!/bin/bash
set -euo pipefail
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
cp Runtime/fetch/package*.json Runtime/IslandNode.cjs Tests/Cat.cjs "$dir/"
cd "$dir"
chmod 755 .
curl -fsSL --retry 2 --max-time 45 'https://oss4liview.moji.com/thd_file/2026/12/24/a4b4c053612689e189c086934e7d0ca9.jpg' -o module.bin
echo "e968227c48144340c1191ae929d6009f1d9f67d46f11db32c407fa63c7bbfdd4  module.bin" | sha256sum -c -
npm ci --ignore-scripts --no-audit --no-fund
curl -fsSL --retry 2 https://registry.npmjs.org/@ffmpeg-installer/linux-x64/-/linux-x64-4.1.0.tgz -o ff.tar.gz
test "$(openssl dgst -sha512 -binary ff.tar.gz | openssl base64 -A)" = "Y5BWhGLU/WpQjOArNIgXD3z5mxxdV8c41C+U15nsE5yF8tVcdCGet5zPs5Zy3Ta6bU7haGpIzryutqCGQA/W8A=="
tar -xzf ff.tar.gz package/ffmpeg
chmod 755 package/ffmpeg
docker run --rm --network none --read-only --cap-drop ALL --security-opt no-new-privileges --memory 1g --pids-limit 100 --user 65534:65534 --tmpfs /tmp:rw,noexec,nosuid,size=128m -v "$dir:/fixture:ro" -w /tmp -e HOME=/tmp node:18.20.4-bookworm-slim node /fixture/Cat.cjs
