#!/bin/bash
# 编译、打包并安装 Markdown 阅读器到 /Applications
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="Markdown Reader"
BUILD="build"
APP="$BUILD/$APP_NAME.app"

echo "==> 清理构建目录"
rm -rf "$BUILD"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "==> 编译 Swift 源码（arm64 + x86_64 通用二进制）"
swiftc -O -target arm64-apple-macos12.0 Sources/*.swift \
    -o "$BUILD/bin-arm64" \
    -framework AppKit -framework WebKit
swiftc -O -target x86_64-apple-macos12.0 Sources/*.swift \
    -o "$BUILD/bin-x86_64" \
    -framework AppKit -framework WebKit
lipo -create -output "$APP/Contents/MacOS/MarkdownReader" \
    "$BUILD/bin-arm64" "$BUILD/bin-x86_64"

echo "==> 复制资源"
cp Info.plist "$APP/Contents/Info.plist"
cp Resources/editor.html Resources/app.css Resources/app.js \
   Resources/marked.min.js Resources/highlight.min.js \
   "$APP/Contents/Resources/"

echo "==> 生成应用图标"
swift Tools/makeicon.swift "$BUILD/icon_1024.png"
ICONSET="$BUILD/AppIcon.iconset"
mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
    sips -z "$s" "$s" "$BUILD/icon_1024.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    d=$((s * 2))
    sips -z "$d" "$d" "$BUILD/icon_1024.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

echo "==> Ad-hoc 签名"
codesign --force --sign - "$APP"

if [ "${INSTALL:-1}" = "1" ]; then
    echo "==> 安装到 /Applications"
    if [ -d "/Applications/$APP_NAME.app" ]; then
        osascript -e "tell application \"$APP_NAME\" to quit" 2>/dev/null || true
        sleep 1
        rm -rf "/Applications/$APP_NAME.app"
    fi
    cp -R "$APP" "/Applications/"
    touch "/Applications/$APP_NAME.app"

    # 刷新 LaunchServices 注册（文件关联）
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
        -f "/Applications/$APP_NAME.app" 2>/dev/null || true

    echo "==> 完成：/Applications/$APP_NAME.app"
else
    echo "==> 完成：${APP}（未安装）"
fi