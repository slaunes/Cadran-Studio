#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
sources=()
for file in Sources/*.swift; do
    if [[ "$file" != Sources/App.swift ]]; then
        sources+=("$file")
    fi
done
swiftc -warnings-as-errors -parse-as-library "${sources[@]}" Tests/Checks.swift -o "$temp/check"
"$temp/check" "$temp"
Tests/Bluetooth/run.sh "$temp/Orbite.face"
