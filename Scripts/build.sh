#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=13.0
workdir=".build/local"
app="dist/Orbit.app"
bundle="$app/Contents"
mkdir -p "$workdir" "$bundle/MacOS" "$bundle/Resources"
swiftc -swift-version 5 -O -whole-module-optimization -emit-library -static -emit-module \
    -module-name OrbitCore Sources/OrbitCore/*.swift -emit-module-path "$workdir/OrbitCore.swiftmodule" -o "$workdir/libOrbitCore.a"
swiftc -swift-version 5 -O -whole-module-optimization -I "$workdir" -L "$workdir" -lOrbitCore \
    Sources/OrbitApp/*.swift -o "$bundle/MacOS/Orbit"
cp Resources/Info.plist "$bundle/Info.plist"
/usr/bin/swift Scripts/Icon.swift .build/Orbit.iconset
/usr/bin/iconutil -c icns .build/Orbit.iconset -o "$bundle/Resources/Orbit.icns"
/usr/bin/codesign --force --sign - --timestamp=none "$app"
/usr/bin/codesign --verify --strict --deep "$app"
echo "$app"
