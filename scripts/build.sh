#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/.build/FluidDemo.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$ROOT/.build/module-cache"
xcrun swiftc -O -target "$(uname -m)-apple-macos13.0" -module-cache-path "$ROOT/.build/module-cache" \
    "$ROOT/metal/Solver.swift" "$ROOT/metal/Scenarios.swift" "$ROOT/metal/Checks.swift" \
    "$ROOT/metal/Interface.swift" "$ROOT/metal/Demo.swift" "$ROOT/metal/main.swift" \
    -o "$APP/Contents/MacOS/FluidDemo"
cp "$ROOT/metal/solver.metal" "$ROOT/metal/render.metal" "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>FluidDemo</string>
<key>CFBundleIdentifier</key><string>edu.csci596.fluiddemo</string>
<key>CFBundleName</key><string>Fluid Lab</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
</dict></plist>
PLIST
printf '%s\n' "$APP"
