#!/bin/zsh
set -eu
root=${0:A:h}
bundle="$root/build/额度仪表.app"
if ! /usr/bin/xcrun --find swiftc >/dev/null 2>&1; then
    print -u2 '请先在终端运行 xcode-select --install，等待命令行工具安装完成后重试。'
    exit 1
fi
export MACOSX_DEPLOYMENT_TARGET=14.0
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
scratch=$(/usr/bin/mktemp -d "$root/build/.icon-XXXXXXXX")
trap '/bin/rm -rf "$scratch"' EXIT
/usr/bin/xcrun --sdk macosx swift "$root/tools/Icon.swift" "$scratch/QuotaOrbit.iconset"
/usr/bin/iconutil -c icns "$scratch/QuotaOrbit.iconset" -o "$bundle/Contents/Resources/QuotaOrbit.icns"
/usr/bin/xcrun --sdk macosx swiftc -O -swift-version 5 \
    "$root/Sources/QuotaCard.swift" "$root/Sources/QuotaReader.swift" \
    "$root/Sources/GeminiNative.swift" "$root/Sources/WidgetPlacement.swift" \
    "$root/Sources/main.swift" -o "$bundle/Contents/MacOS/QuotaOrbit"
/bin/cp "$root/Resources/Info.plist" "$bundle/Contents/Info.plist"
/bin/cp "$root/Readers/codex_quota.py" "$root/Readers/antigravity_quota.py" "$bundle/Contents/Resources/"
/usr/bin/codesign --force --sign - "$bundle"
/usr/bin/codesign --verify --strict "$bundle"
print "构建完成：$bundle"
