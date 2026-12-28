#!/bin/bash
set -euo pipefail
# Reuse the fixed SHA-256 fixture and Node runtime. No Git checkout, keys or host sockets in the test container.
sed '/^docker run/,$d' Tests/Cat.sh > "$RUNNER_TEMP/prepare.sh"
src="$PWD"
source "$RUNNER_TEMP/prepare.sh"
cp "$src/Tests/Matrix.cjs" .
docker build -t ruins-check - <<'EOF'
FROM node:18.20.4-bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends ffmpeg ca-certificates && rm -rf /var/lib/apt/lists/*
EOF
sed -i '/console.log(.PASS: Cat play/a\  await require("./Matrix.cjs")({call,config,src,ff,child})' Cat.cjs
docker network create --subnet=172.30.221.0/24 ruins-public
sudo iptables -N RUINS_SITE
sudo iptables -I DOCKER-USER 1 -s 172.30.221.0/24 -j RUINS_SITE
sudo iptables -I INPUT 1 -s 172.30.221.0/24 -j REJECT
for addr in 0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12 192.168.0.0/16 198.18.0.0/15 224.0.0.0/4 240.0.0.0/4 168.63.129.16;do sudo iptables -A RUINS_SITE -d "$addr" -j REJECT;done
sudo iptables -A RUINS_SITE -p tcp -m multiport --dports 80,443 -j RETURN
sudo iptables -A RUINS_SITE -j REJECT
docker run --rm --network ruins-public --read-only --cap-drop ALL --security-opt no-new-privileges --memory 2g --pids-limit 160 --user 65534:65534 --tmpfs /tmp:rw,noexec,nosuid,size=160m -v "$dir:/fixture:ro" -w /tmp -e FOCUS="${FOCUS:-all}" -e HOME=/tmp ruins-check node /fixture/Cat.cjs
