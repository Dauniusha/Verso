#!/bin/bash
# Developer build. The resulting app is standalone and doesn't need Xcode.
set -eu
cd "$(dirname "$0")/.."
mkdir -p build
work=$(mktemp -d "$PWD/build/export.XXXXXX")
app="$work/Перенос в Версо.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
for arch in arm64 x86_64; do
    xcrun swiftc -module-cache-path build/cache -O -target "$arch-apple-macos13.0" -parse-as-library \
        Verso/Import/BooksPackage.swift Tools/ExportBooks.swift -o "$work/$arch"
done
xcrun lipo -create "$work/arm64" "$work/x86_64" -output "$contents/MacOS/ExportBooks"
xcrun actool Verso/VersoBook.icon --app-icon VersoBook --platform macosx --target-device mac \
    --minimum-deployment-target 13.0 --compile "$contents/Resources" --output-partial-info-plist "$work/icon.plist"
cat > "$contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Перенос в Версо</string>
  <key>CFBundleDevelopmentRegion</key><string>ru</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleExecutable</key><string>ExportBooks</string>
  <key>CFBundleIdentifier</key><string>dev.polya.books-export</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleIconFile</key><string>VersoBook</string>
  <key>CFBundleIconName</key><string>VersoBook</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - "$app"
codesign --verify --strict "$app"
ditto -c -k --keepParent "$app" "$work/Verso-Mac.zip"
mv "$work/Verso-Mac.zip" Verso-Mac.zip
echo "$app"
