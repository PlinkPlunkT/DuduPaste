#!/bin/bash
# 重新生成 Resources/AppIcon.icns（改了图标才需要跑）
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d); trap 'rm -rf "$out"' EXIT
swiftc Tools/icon.swift -o "$out/icon"; "$out/icon" "$out/1024.png"
set="$out/AppIcon.iconset"; mkdir "$set"; mkdir -p Resources
for s in 128 256 512; do
  sips -z $s $s "$out/1024.png" --out "$set/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) "$out/1024.png" --out "$set/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$set" -o Resources/AppIcon.icns
[ $# -gt 0 ] && cp "$out/1024.png" "$1"
echo "完成: Resources/AppIcon.icns"
