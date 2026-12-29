#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [ "$(id -u)" = 0 ]; then echo "请以普通用户运行构建脚本"; exit 1; fi
app=build/AwakeDots.app
iconset=build/AwakeDots.iconset
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$iconset"
cp Info.plist "$app/Contents/"
clang -fobjc-arc -mmacosx-version-min=12.0 -framework Cocoa Icon.m -o build/draw-icon
build/draw-icon build/AwakeDots.png
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" build/AwakeDots.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
  retina=$((size * 2))
  sips -z "$retina" "$retina" build/AwakeDots.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/AwakeDots.icns"
clang -fobjc-arc -mmacosx-version-min=12.0 -framework Cocoa -framework QuartzCore StayAwake.m -o "$app/Contents/MacOS/StayAwake"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
"$app/Contents/MacOS/StayAwake" --test
hash=$(codesign -dv --verbose=4 "$app" 2>&1 | sed -n 's/^CDHash=//p')
test "${#hash}" = 40
clang -fobjc-arc -mmacosx-version-min=12.0 -framework Foundation -framework Security -DOWNER=$(id -u) -DHASH="\"$hash\"" Guard.m -o build/Guard
codesign --force --sign - build/Guard
cp helper.plist uninstall.command build/
guard=$(shasum -a 256 build/Guard | cut -d' ' -f1)
plist=$(shasum -a 256 helper.plist | cut -d' ' -f1)
sed "s/@GUARD_SHA@/$guard/g;s/@PLIST_SHA@/$plist/g" install.in > build/install.command
chmod +x build/*.command
echo "完成。打开 build/AwakeDots.app 即可使用。"
