#!/bin/bash
set -euo pipefail
usage() {
  echo 'Usage: scripts/native_guide.sh [--verify|--tours] [--pages page[,page...] | --all]'
}
case "${1:-}" in
  --help|-h) usage; exit 0 ;;
  --verify|--tours)
    case "${2:-}" in
      --pages)
        if [[ $# != 3 || -z "$3" ]]; then usage >&2; exit 2; fi
        export GUIDE_TEST_PAGES="$3"
        ;;
      --all)
        if [[ $# != 2 ]]; then usage >&2; exit 2; fi
        unset GUIDE_TEST_PAGES
        ;;
      '')
        if [[ $# != 1 || -z "${GUIDE_TEST_PAGES:-}" ]]; then usage >&2; exit 2; fi
        ;;
      *) usage >&2; exit 2 ;;
    esac
    ;;
  '') if [[ $# != 0 ]]; then usage >&2; exit 2; fi ;;
  *) usage >&2; exit 2 ;;
esac
cd "$(dirname "$0")/.."
work="$PWD/build/native-guide"
app="$work/PeekatShot Guide.app"
resources="$app/Contents/Resources"
mkdir -p "$resources" "$app/Contents/MacOS"
python3 scripts/guide_sources.py
args=(--package-path "$work/package" --scratch-path "$work/native-swift" -Xswiftc -DNATIVE_GUIDE)
swift build "${args[@]}" --product SnapPin
bin=$(swift build "${args[@]}" --show-bin-path)
cp "$bin/SnapPin" "$work/Guide.new"
mv "$work/Guide.new" "$app/Contents/MacOS/PeekatGuide"
cp docs/features.js "$resources/"
cp -R Sources/SnapPinCore/MosaicStickers Sources/SnapPin/ToolbarIcons "$resources/"
cp Resources/PeekatIcon.png "$resources/"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.peekatshot.NativeGuide</string>
<key>CFBundleName</key><string>PeekatShot Guide</string>
<key>CFBundleExecutable</key><string>PeekatGuide</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$app"
if [[ "${1:-}" == "--tours" ]]; then
  "$app/Contents/MacOS/PeekatGuide" --tours "$work"
elif [[ "${1:-}" == "--verify" ]]; then
  "$app/Contents/MacOS/PeekatGuide" --verify "$work/preview.png"
else
  open -n "$app"
fi
