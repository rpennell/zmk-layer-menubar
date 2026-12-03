#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build
xcrun swiftc -O -o .build/zmk-layer-menubar Sources/main.swift -framework AppKit -framework IOKit
.build/zmk-layer-menubar --self-test
