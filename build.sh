#!/bin/zsh
set -eu
cd "${0:A:h}"
mkdir -p build
build_dir=$(mktemp -d /private/tmp/clipboard-shelf-build.XXXXXX)
trap 'rm -rf "$build_dir"' EXIT
app="$build_dir/Paste.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/帮助.html Resources/Paste.icns "$app/Contents/Resources/"
if [[ "${1:-}" == "--universal" ]]; then
  for arch in arm64 x86_64; do
    xcrun swiftc -O -swift-version 5 -target "$arch-apple-macos14.0" -module-name Shelf Sources/*.swift -o "$build_dir/Shelf-$arch"
  done
  xcrun lipo -create "$build_dir/Shelf-arm64" "$build_dir/Shelf-x86_64" -output "$app/Contents/MacOS/Shelf"
else
  xcrun swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos14.0" -module-name Shelf Sources/*.swift -o "$app/Contents/MacOS/Shelf"
fi
cp Info.plist "$app/Contents/Info.plist"
xattr -cr "$app"
codesign --force --timestamp=none --sign "${SHELF_SIGN_IDENTITY:--}" "$app"
codesign --verify --strict "$app"
ditto --norsrc --noextattr "$app" "$PWD/build/Paste.app"
xattr -cr "$PWD/build/Paste.app"
codesign --verify "$PWD/build/Paste.app"
echo "$PWD/build/Paste.app"
