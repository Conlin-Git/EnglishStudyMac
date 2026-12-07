#!/bin/zsh
set -eu
cd "${0:A:h:h}"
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
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
archive="dist/Shiti-macOS-arm64.zip"
stage=$(mktemp -d dist/.release.XXXXXXXX)
trap 'rmdir "$stage" 2>/dev/null || true' EXIT
ditto -c -k --norsrc --keepParent "$bundle" "$stage/Shiti-macOS-arm64.zip"
mv -f "$stage/Shiti-macOS-arm64.zip" "$archive"
