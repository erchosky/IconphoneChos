#!/bin/sh
# Compila y monta IconphoneChos.app (solo hace falta Xcode). Iconos — Copyright © 2026.
set -e
cd "$(dirname "$0")"
swift build -c release
app=build/IconphoneChos.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/AppIcon.icns "$app/Contents/Resources/"
cp "$(swift build -c release --show-bin-path)/Iconos" "$app/Contents/MacOS/IconphoneChos"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>IconphoneChos</string>
  <key>CFBundleIdentifier</key><string>app.iconos.mac</string>
  <key>CFBundleExecutable</key><string>IconphoneChos</string>
  <key>CFBundleDevelopmentRegion</key><string>es</string>
  <key>CFBundleLocalizations</key><array><string>es</string></array>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>Copyright © 2026. Todos los derechos reservados.</string>
</dict></plist>
PLIST
# SwiftPM apunta el SDK mínimo en vez del real, y macOS le daría a la app el aspecto antiguo (sin cristal)
binary="$app/Contents/MacOS/IconphoneChos"
vtool -set-build-version macos 15.0 "$(xcrun --show-sdk-version)" -replace -output "$binary" "$binary" 2>/dev/null
codesign --force --sign - "$app"
echo "Listo: $(pwd)/$app"
