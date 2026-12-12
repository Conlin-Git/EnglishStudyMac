#!/bin/zsh
set -eu
cd "${0:A:h:h}"
if [[ "${1:-}" != --app-only ]]; then exec bash scripts/release.sh package; fi
swift build --arch arm64 -c release --disable-sandbox
bin=$(swift build --arch arm64 -c release --show-bin-path --disable-sandbox)
if [[ "$(lipo -archs "$bin/EnglishStudy")" != arm64 ]]; then
  print -u2 "发布包必须仅包含 arm64 架构"
  exit 1
fi
bundle="dist/拾题.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp "$bin/EnglishStudy" "$bundle/Contents/MacOS/EnglishStudy"
cp Packaging/Info.plist "$bundle/Contents/Info.plist"
cp Packaging/AppIcon.icns "$bundle/Contents/Resources/AppIcon.icns"
cp Packaging/使用指南.txt "$bundle/Contents/Resources/使用指南.txt"
cp Packaging/界面规范.txt "$bundle/Contents/Resources/界面规范.txt"
cp Packaging/教学复核记录.txt "$bundle/Contents/Resources/教学复核记录.txt"
# 去掉 SwiftPM 调试映射中的绝对路径，保留 .build 下的原始二进制。
/usr/bin/strip -S "$bundle/Contents/MacOS/EnglishStudy"
# 固定品牌证书的公开指纹。缺少对应私钥时停止构建。
source scripts/release.conf
codesign --force --sign "$identity" "$bundle"
codesign --verify --strict "$bundle"
