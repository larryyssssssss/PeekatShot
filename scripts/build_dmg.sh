#!/usr/bin/env zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="PeekatShot"
VERSION="${1:-${APP_VERSION:-1.0.0}}"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
DMG_STAGING="$BUILD_DIR/dmg_staging"
DMG_PATH="$BUILD_DIR/${APP_NAME}-${VERSION}-macOS.dmg"
LATEST_DMG_PATH="$BUILD_DIR/${APP_NAME}-latest-macOS.dmg"

if [[ ! -d "$APP_BUNDLE" ]]; then
    echo "==> 未发现已构建的 $APP_BUNDLE，先执行 build_app.sh..."
    APP_VERSION="$VERSION" "$ROOT_DIR/scripts/build_app.sh"
fi

echo "==> 准备 DMG 拖拽安装目录（包含 Peekat.app 与 Applications 快捷方式）..."
rm -rf "$DMG_STAGING" "$DMG_PATH" "$LATEST_DMG_PATH"
mkdir -p "$DMG_STAGING"
ditto "$APP_BUNDLE" "$DMG_STAGING/$APP_NAME.app"
ln -s /Applications "$DMG_STAGING/Applications"

cat > "$DMG_STAGING/Install Guide.txt" <<'EOF'
PeekatShot Installation Guide / 安装说明
==================================================

[English]
1. Drag PeekatShot.app into the Applications folder.
2. Launch PeekatShot from Applications (a viewfinder icon will appear in the menu bar).
3. If macOS Gatekeeper blocks the first launch (unsigned open-source build), run once in Terminal:
   xattr -cr /Applications/PeekatShot.app
4. Follow the onboarding guide and drag the PeekatShot icon straight into System Settings -> Screen Recording / Accessibility.

[简体中文]
1. 将 PeekatShot.app 拖动到右侧「Applications（应用程序）」文件夹中。
2. 从「应用程序」启动 PeekatShot（菜单栏会出现取景框图标）。
3. 若首次打开提示「无法验证开发者」或「已损坏」，请在终端执行一次：
   xattr -cr /Applications/PeekatShot.app
4. 首次启动会自动弹出新手引导，可直接将 PeekatShot 图标拖进「系统设置 → 屏幕录制 / 辅助功能」秒速授权。
EOF

echo "==> 生成压缩 DMG 安装镜像：$DMG_PATH ..."
hdiutil create \
    -volname "$APP_NAME $VERSION" \
    -srcfolder "$DMG_STAGING" \
    -ov \
    -format UDZO \
    "$DMG_PATH"

cp "$DMG_PATH" "$LATEST_DMG_PATH"
rm -rf "$DMG_STAGING"

echo ""
echo "✅ DMG 安装包构建完成："
ls -lh "$DMG_PATH" "$LATEST_DMG_PATH"
