#!/bin/zsh
# 构建 ViewHub 桌面 App（原生 SwiftUI）+ 命令行版 viewhub-cli
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
cd "$HERE"

APP_NAME="ViewHub"
APP="$HERE/build/$APP_NAME.app"
BIN_NAME="ViewHub"

mkdir -p build

# 指定最低系统版本为 macOS 13（否则 swiftc 默认按本机 27.x 编译，旧系统上会被拒）
DEPLOY_TARGET="$(uname -m)-apple-macos13.0"

echo "==> 编译 App 二进制"
swiftc -O -swift-version 5 -target "$DEPLOY_TARGET" \
  Sources/Core.swift Sources/Remote.swift Sources/UI.swift Sources/AppMain.swift \
  -o "build/$BIN_NAME"

echo "==> 组装 .app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "build/$BIN_NAME" "$APP/Contents/MacOS/$BIN_NAME"
cp -R setup "$APP/Contents/Resources/setup"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
    <key>CFBundleDisplayName</key><string>$APP_NAME</string>
    <key>CFBundleName</key><string>$APP_NAME</string>
    <key>CFBundleExecutable</key><string>$BIN_NAME</string>
    <key>CFBundleIdentifier</key><string>io.github.viewhub.app</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.3.0</string>
    <key>CFBundleVersion</key><string>3</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key><string>Any File</string>
            <key>CFBundleTypeRole</key><string>Viewer</string>
            <key>LSHandlerRank</key><string>Alternate</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>public.item</string>
                <string>public.folder</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
PLIST

echo "==> 生成图标"
if [ ! -f build/AppIcon.icns ]; then
  rm -rf build/AppIcon.iconset
  swift tools/makeicon.swift build/AppIcon.iconset >/dev/null
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

echo "==> ad-hoc 签名"
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || codesign --force --deep --sign - "$APP"

echo "==> 编译命令行版"
mkdir -p build/cli
cat Sources/Core.swift Sources/CLIMain.swift > build/cli/main.swift
swiftc -O -swift-version 5 -target "$DEPLOY_TARGET" build/cli/main.swift -o build/viewhub-cli
mkdir -p "$HOME/bin"
cp build/viewhub-cli "$HOME/bin/viewhub"
ln -sf "$HOME/bin/viewhub" "$HOME/bin/chuanfile"   # 兼容旧命令名
cp build/viewhub-cli "$APP/Contents/MacOS/viewhub-cli"

if [ "${1:-}" = "--install" ]; then
  echo "==> 安装到 /Applications"
  rm -rf "/Applications/$APP_NAME.app"
  cp -R "$APP" "/Applications/$APP_NAME.app"
  codesign --force --deep --sign - "/Applications/$APP_NAME.app" >/dev/null 2>&1 || true
  echo "==> 桌面快捷方式（Finder 替身）"
  if [ ! -e "$HOME/Desktop/$APP_NAME" ]; then
    osascript -e "tell application \"Finder\" to make new alias file at (POSIX file \"$HOME/Desktop\") to (POSIX file \"/Applications/$APP_NAME.app\")" >/dev/null 2>&1 \
      || ln -s "/Applications/$APP_NAME.app" "$HOME/Desktop/$APP_NAME.app"
  fi
  echo "已安装：/Applications/$APP_NAME.app"
fi
echo "构建完成：$APP"
