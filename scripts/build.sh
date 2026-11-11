#!/bin/zsh
# Builds build/Elektron SysEx Inspector.app and build/syx-inspect with swiftc (Command Line Tools only, no SwiftPM/Xcode).
# Usage: scripts/build.sh [--install]   (--install copies the app to /Applications)
set -euo pipefail
root=${0:A:h:h}
build=$root/build
app="$build/Elektron SysEx Inspector.app"
# The macOS 27 SDK turns @State into a SwiftUI macro whose plugin only ships with Xcode, so pin an older SDK.
sdks=/Library/Developer/CommandLineTools/SDKs
sdk=""
for candidate in MacOSX26.5.sdk MacOSX26.sdk MacOSX15.2.sdk MacOSX.sdk; do
  [[ -d $sdks/$candidate ]] && { sdk=$sdks/$candidate; break; }
done
[[ -n $sdk ]] || sdk=$(xcrun --show-sdk-path)
flags=(-O -swift-version 6 -warnings-as-errors -sdk $sdk -target arm64-apple-macos14.0)
core=($root/Sources/Core/*.swift)
midi=($root/Sources/MIDI/*.swift)

mkdir -p $build
swiftc $flags $core $midi $root/Sources/CLI/main.swift -o $build/syx-inspect
swiftc $flags -parse-as-library $core $midi $root/Sources/App/*.swift -o $build/ElektronSysExInspector

rm -rf $app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp $build/ElektronSysExInspector "$app/Contents/MacOS/"
cp $root/Resources/Info.plist "$app/Contents/"
codesign --force --sign - "$app" >/dev/null
echo "built: $app"

if [[ ${1:-} == --install ]]; then
  rm -rf "/Applications/Elektron SysEx Inspector.app"
  cp -R "$app" /Applications/
  echo "installed: /Applications/Elektron SysEx Inspector.app"
fi
