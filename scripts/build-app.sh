#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
project_dir="${script_dir:h}"
output_dir="${project_dir}/dist/HotMic.app"
app_version="${HOTMIC_VERSION:-1.0.0}"
app_version="${app_version#v}"

cd "$project_dir"
swift build -c release --arch arm64 --arch x86_64
mkdir -p "$output_dir/Contents/MacOS" "$output_dir/Contents/Resources"
cp ".build/apple/Products/Release/HotMic" "$output_dir/Contents/MacOS/HotMic"
cat > "$output_dir/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>HotMic</string>
  <key>CFBundleIdentifier</key><string>local.hotmic.app</string>
  <key>CFBundleName</key><string>HotMic</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$app_version</string>
  <key>CFBundleVersion</key><string>$app_version</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
</dict></plist>
PLIST
codesign --force --deep --sign - "$output_dir"
echo "Built $output_dir"
