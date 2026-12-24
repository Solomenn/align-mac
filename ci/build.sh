#!/bin/bash
# 编译 AlignMac.app（Apple 芯片和 Intel 芯片的 Mac 都能运行）；带参数 test 时，再编译测试工具
set -euo pipefail
cd "$(dirname "$0")/.."
rm -rf build && mkdir -p build
for ARCH in arm64 x86_64; do
  swiftc -O -parse-as-library -target "$ARCH-apple-macos13" Sources/AlignMac.swift -o "build/arch-$ARCH"
done
APP=build/AlignMac.app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create -output "$APP/Contents/MacOS/AlignMac" build/arch-arm64 build/arch-x86_64
cp Info.plist "$APP/Contents/Info.plist"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --deep -s - --identifier com.solomenn.alignmac "$APP"
[ "${1:-}" = test ] || exit 0

swiftc -O -parse-as-library ci/Mouse.swift -o build/Mouse
swiftc -O -parse-as-library ci/Ctl.swift -o build/Ctl
swiftc -O -parse-as-library ci/Dummy.swift -o build/Dummy
# 四个测试程序：名字、开几个窗口、特别的行为（late：打开 1 秒后自己改窗口大小；big：窗口不能小于 700×500；fixed：大小固定）
while read -r NAME COUNT MODE; do
  D=build/$NAME.app/Contents
  mkdir -p "$D/MacOS"
  cp build/Dummy "$D/MacOS/$NAME"
  cat > "$D/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>$NAME</string>
<key>CFBundleIdentifier</key><string>com.solomenn.dummy.$NAME</string>
<key>CFBundleName</key><string>$NAME</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>DummyCount</key><integer>$COUNT</integer>
<key>DummyMode</key><string>$MODE</string>
</dict></plist>
PLIST
  codesign --force -s - "build/$NAME.app"
done <<'LIST'
Alpha 2 plain
Beta 1 late
Gamma 1 big
Delta 1 fixed
LIST
