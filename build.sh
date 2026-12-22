#!/bin/bash
# ./build.sh           编译并装到 ~/Applications/DuduPaste.app（不放项目文件夹：iCloud 同步会加属性，破坏签名）
# ./build.sh release   打 Intel 和 Apple 芯片通用的 zip，放在 dist/
set -euo pipefail
cd "$(dirname "$0")"
version=1.0.2
mode="${1:-install}"
out=$(mktemp -d); trap 'rm -rf "$out"' EXIT
app="$out/DuduPaste.app"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

archs=("$(uname -m)"); [ "$mode" = release ] && archs=(arm64 x86_64)
pids=()
for a in "${archs[@]}"; do
  swiftc -O -target "$a-apple-macosx13.0" Sources/Core/*.swift Sources/App/*.swift -o "$out/$a" & pids+=($!)
done
for p in "${pids[@]}"; do wait "$p"; done
lipo -create "${archs[@]/#/$out/}" -output "$app/Contents/MacOS/DuduPaste"

cp Resources/AppIcon.icns LICENSE "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>app.dudupaste</string>
  <key>CFBundleName</key><string>DuduPaste</string>
  <key>CFBundleExecutable</key><string>DuduPaste</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$version</string>
  <key>CFBundleDevelopmentRegion</key><string>zh-Hans</string>
  <key>CFBundleLocalizations</key><array><string>zh-Hans</string></array>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$app"
codesign --verify --strict "$app"

if [ "$mode" = release ]; then
  mkdir -p dist; zip="dist/DuduPaste-$version.zip"; rm -f "$zip"
  ditto -c -k --keepParent "$app" "$zip"
  echo "完成: $zip"; shasum -a 256 "$zip"
else
  dest="$HOME/Applications/DuduPaste.app"
  mkdir -p "$HOME/Applications"
  pkill -x DuduPaste && sleep 0.5 || true
  rm -rf "$dest"; mv "$app" "$dest"
  # 重新编译后旧的“辅助功能”授权就失效了，但系统设置里还显示开着；清掉它，才能重新开
  tccutil reset Accessibility app.dudupaste >/dev/null 2>&1 || true
  echo "完成: $dest"
fi
