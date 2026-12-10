#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build
xcrun swiftc -O -o .build/zmk-layer-menubar Sources/*.swift -framework AppKit -framework IOKit -framework Carbon
.build/zmk-layer-menubar --self-test
