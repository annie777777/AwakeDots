#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [ "$(id -u)" = 0 ]; then echo "请以普通用户运行构建脚本"; exit 1; fi
app=build/AwakeDots.app
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
clang -fobjc-arc -mmacosx-version-min=12.0 -framework Cocoa StayAwake.m -o "$app/Contents/MacOS/StayAwake"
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
