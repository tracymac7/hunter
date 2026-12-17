#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
dest="${1:-$PWD/build}/Hunter.app"
mkdir -p "$dest/Contents/MacOS" "$dest/Contents/Resources" "$PWD/build-cache"
swiftc -module-cache-path "$PWD/build-cache/macos14" -target arm64-apple-macosx14.0 -O Engine.swift Platform.swift RedAccount.swift StationSearch.swift LeadAnalysis.swift Comment.swift CodexSearch.swift Controller.swift Workspace.swift App.swift -o "$dest/Contents/MacOS/FrameDesk"
swiftc -module-cache-path "$PWD/build-cache/host" MakeIcon.swift -o build-cache/make-icon
(cd build-cache && ./make-icon && iconutil -c icns Frame.iconset)
cp build-cache/Frame.icns "$dest/Contents/Resources/"
cp Info.plist "$dest/Contents/"
plutil -lint "$dest/Contents/Info.plist"
codesign --force --sign - "$dest"
codesign --verify --strict --verbose=2 "$dest"
