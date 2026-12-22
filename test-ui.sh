#!/bin/bash
# 界面自测。会在屏幕底部弹出约 20 秒，期间别点鼠标。参数：截图存放目录
set -euo pipefail
cd "$(dirname "$0")"
shots="${1:?用法: ./test-ui.sh 截图目录}"; mkdir -p "$shots"
out=$(mktemp -d); trap 'rm -rf "$out"; defaults delete app.dudupaste.test 2>/dev/null || true' EXIT
defaults delete app.dudupaste.test 2>/dev/null || true
# 换一个不会撞上的快捷键
defaults write app.dudupaste.test shortcut -dict code -int 9 modifiers -int 6912 label "⌃⌥⇧⌘V"
sips -Z 700 -s format png Resources/AppIcon.icns --out "$shots/sample.png" >/dev/null
swiftc -target "$(uname -m)-apple-macosx13.0" Sources/Core/*.swift $(ls Sources/App/*.swift | grep -v main.swift) Tests/ui/main.swift -o "$out/ui"
DUDUPASTE_TEST="$out/data" "$out/ui" "$shots"
