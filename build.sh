#!/bin/zsh
# Builds CursorHop.app. Run `./build.sh install` to copy it to ~/Applications and open it.
set -euo pipefail
cd "${0:A:h}"

APP=build/CursorHop.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
swiftc -O -target arm64-apple-macos14.0 -o "$APP/Contents/MacOS/CursorHop" Sources/main.swift
cp Info.plist "$APP/Contents/"
codesign --force --sign - "$APP"
echo "Built $APP"

if [[ "${1:-}" == "install" ]]; then
  pkill -x CursorHop || true
  # Each ad-hoc build has a new signature, so an old Accessibility grant no longer
  # applies. Clear it so macOS asks again instead of failing without a word.
  tccutil reset Accessibility local.cursorhop.CursorHop >/dev/null 2>&1 || true
  rm -rf ~/Applications/CursorHop.app
  cp -R "$APP" ~/Applications/
  open ~/Applications/CursorHop.app
  echo "Installed to ~/Applications/CursorHop.app"
fi
