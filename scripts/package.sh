#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir -p .build/release "$stage/zmk-layer-menubar"
for arch in arm64 x86_64; do
  xcrun swiftc -O -target "$arch-apple-macos13.0" \
    -o "$stage/$arch" Sources/*.swift \
    -framework AppKit -framework IOKit -framework Carbon
done
xcrun lipo -create "$stage/arm64" "$stage/x86_64" \
  -output "$stage/zmk-layer-menubar/zmk-layer-menubar"
codesign --force --sign - "$stage/zmk-layer-menubar/zmk-layer-menubar"
architectures=$(xcrun lipo -archs "$stage/zmk-layer-menubar/zmk-layer-menubar")
case "$architectures" in
  'arm64 x86_64'|'x86_64 arm64') ;;
  *) echo "Unexpected architectures: $architectures" >&2; exit 1 ;;
esac
"$stage/zmk-layer-menubar/zmk-layer-menubar" --self-test
cp README.md "$stage/zmk-layer-menubar/README.md"
archive="$PWD/.build/release/zmk-layer-menubar-macos-universal.zip"
ditto -c -k --norsrc --noextattr --keepParent "$stage/zmk-layer-menubar" "$archive"
app="$stage/dmg/ZMK Layer.app"
mkdir -p "$app/Contents/MacOS"
cp "$stage/zmk-layer-menubar/zmk-layer-menubar" "$app/Contents/MacOS/"
cp packaging/Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
cp README.md "$stage/dmg/README.md"
ln -s /Applications "$stage/dmg/Applications"
hdiutil create -ov -format UDZO -volname 'ZMK Layer' \
  -srcfolder "$stage/dmg" .build/release/zmk-layer-menubar-macos-universal.dmg
hdiutil verify .build/release/zmk-layer-menubar-macos-universal.dmg
cd .build/release
shasum -a 256 zmk-layer-menubar-macos-universal.zip zmk-layer-menubar-macos-universal.dmg > SHA256SUMS
