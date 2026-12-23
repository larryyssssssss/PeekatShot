#!/usr/bin/env zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="PeekatShot"
EXEC_NAME="SnapPin"
BUNDLE_ID="com.snappin.app"
VERSION="${APP_VERSION:-1.1.1}"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
ICONSET_DIR="$BUILD_DIR/$APP_NAME.iconset"
ICNS_PATH="$BUILD_DIR/$APP_NAME.icns"

# 使用 Xcode 正式 macOS SDK，避免 CommandLineTools 软链缺失导致失败
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
echo "==> macOS SDK: $SDKROOT"
echo "==> Building $APP_NAME v$VERSION..."

echo "==> 1/4 编译 Release 二进制..."
cd "$ROOT_DIR"
if [[ "${APP_UNIVERSAL_BUILD:-0}" == "1" ]]; then
    mkdir -p "$BUILD_DIR"
    slices=()
    for architecture in arm64 x86_64; do
        scratch_dir="$BUILD_DIR/swift-$architecture"
        swift build -c release --arch "$architecture" --scratch-path "$scratch_dir"
        slice_dir="$(swift build -c release --arch "$architecture" --scratch-path "$scratch_dir" --show-bin-path)"
        slices+=("$slice_dir/$EXEC_NAME")
    done
    BIN_PATH="$BUILD_DIR/$EXEC_NAME-universal"
    xcrun lipo -create "${slices[@]}" -output "$BIN_PATH"
    for architecture in arm64 x86_64; do
        xcrun lipo "$BIN_PATH" -verify_arch "$architecture"
    done
else
    swift build -c release
    BIN_PATH="$(swift build -c release --show-bin-path)/$EXEC_NAME"
fi

echo "==> 2/4 生成 Peekat 应用图标 ($APP_NAME.icns)..."
rm -rf "$ICONSET_DIR" "$ICNS_PATH"
mkdir -p "$BUILD_DIR"
swift "$ROOT_DIR/scripts/generate_icon.swift" "$ICONSET_DIR" "${APP_ICON_PATH:-$ROOT_DIR/Resources/PeekatIcon.png}"
iconutil -c icns "$ICONSET_DIR" -o "$ICNS_PATH"
rm -rf "$ICONSET_DIR"

echo "==> 3/4 组装 $APP_NAME.app 应用包..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$ROOT_DIR/LICENSE" "$APP_BUNDLE/Contents/Resources/LICENSE"
cp "$ROOT_DIR/BRAND.md" "$APP_BUNDLE/Contents/Resources/BRAND.md"
cp -R "$ROOT_DIR/Sources/SnapPinCore/MosaicStickers" "$APP_BUNDLE/Contents/Resources/"
cp -R "$ROOT_DIR/Sources/SnapPin/ToolbarIcons" "$APP_BUNDLE/Contents/Resources/"
cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp "$ICNS_PATH" "$APP_BUNDLE/Contents/Resources/$APP_NAME.icns"
rm -f "$ICNS_PATH"

cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDocumentTypes</key>
    <array><dict>
        <key>CFBundleTypeName</key><string>Image</string>
        <key>CFBundleTypeRole</key><string>Viewer</string>
        <key>LSHandlerRank</key><string>Alternate</string>
        <key>LSItemContentTypes</key><array><string>public.png</string><string>public.jpeg</string><string>public.tiff</string></array>
    </dict></array>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>en</string>
        <string>zh_CN</string>
    </array>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>${APP_NAME}.icns</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${VERSION}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
    <key>NSDesktopFolderUsageDescription</key>
    <string>PeekatShot needs access to your Desktop folder to save screenshots.</string>
    <key>NSDocumentsFolderUsageDescription</key>
    <string>PeekatShot needs access to your Documents folder to save screenshots.</string>
    <key>NSDownloadsFolderUsageDescription</key>
    <string>PeekatShot needs access to your Downloads folder to save screenshots.</string>
</dict>
</plist>
EOF

echo -n "APPL????" > "$APP_BUNDLE/Contents/PkgInfo"

echo "==> 4/4 执行代码签名（优先使用本机固定 Apple Development 证书，签名变化时可能需要重新授权）..."
SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development|Peekat Local|SnapPin Local/{print $2; exit}')"
if [[ -n "$SIGN_IDENTITY" ]]; then
    echo "    使用固定签名证书: $SIGN_IDENTITY"
    codesign --force --deep --sign "$SIGN_IDENTITY" --identifier "$BUNDLE_ID" "$APP_BUNDLE"
else
    echo "    未找到固定证书，回退本地 ad-hoc 签名"
    codesign --force --deep --sign - --identifier "$BUNDLE_ID" "$APP_BUNDLE"
fi

echo ""
echo "✅ 打包完成：$APP_BUNDLE"
du -sh "$APP_BUNDLE"
echo "👉 运行应用：open \"$APP_BUNDLE\""
echo "👉 安装到应用程序：cp -R \"$APP_BUNDLE\" /Applications/"
