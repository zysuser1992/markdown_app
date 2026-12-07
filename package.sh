#!/bin/bash
# 构建可分发的 DMG 安装包（用户下载后拖入 Applications 即装）
set -euo pipefail
cd "$(dirname "$0")"

# 只构建不安装
INSTALL=0 ./build.sh

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist)
STAGING="build/dmg"
DMG="build/MarkdownReader-${VERSION}.dmg"

echo "==> 组装 DMG 内容"
rm -rf "$STAGING"
mkdir -p "$STAGING"
cp -R "build/Markdown Reader.app" "$STAGING/"
ln -s /Applications "$STAGING/Applications"

echo "==> 生成 DMG"
rm -f "$DMG"
hdiutil create -volname "Markdown Reader" -srcfolder "$STAGING" -ov -format UDZO "$DMG"

echo "==> 完成：$DMG"