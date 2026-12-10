#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
bundle="../Cadran Studio.app"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
contents="$stage/Cadran Studio.app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
swiftc -target "$(uname -m)-apple-macosx14.0" -O -whole-module-optimization -parse-as-library Sources/*.swift -o "$contents/MacOS/CadranStudio"
cp Info.plist "$contents"
cp AppIcon.icns COPYING NOTICE "$contents/Resources/"
mkdir "$contents/Resources/CadranStudio"
cp -R Sources Tests Info.plist AppIcon.icns COPYING NOTICE build.sh "$contents/Resources/CadranStudio/"
if [[ -d Presets ]]; then
    cp -R Presets "$contents/Resources/CadranStudio/"
fi
codesign --force --sign - "$stage/Cadran Studio.app"
codesign --verify --strict "$stage/Cadran Studio.app"
ditto "$stage/Cadran Studio.app" "$bundle"
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
