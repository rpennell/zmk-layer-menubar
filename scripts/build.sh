#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build
xcrun swiftc -O -o .build/zmk-layer-menubar Sources/*.swift -framework AppKit -framework IOKit -framework Carbon
if [ -n "${ZMK_SIGN_IDENTITY:-}" ]; then
  codesign --force --sign "$ZMK_SIGN_IDENTITY" --identifier com.rpennell.zmk-layer-menubar .build/zmk-layer-menubar
  codesign --verify --strict .build/zmk-layer-menubar
fi
.build/zmk-layer-menubar --self-test
cp examples/toucan2/layouts.json .build/default-layouts.json
