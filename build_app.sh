#!/bin/bash
#
# Build LUT Compressor Mac App
#

set -e

echo "Building LUT Compressor.app..."

APP_NAME="LUT Compressor"
BUNDLE_ID="com.slytechnical.lutcompressor"
VERSION="1.0"

# Create app bundle structure
rm -rf "$APP_NAME.app"
mkdir -p "$APP_NAME.app/Contents/MacOS"
mkdir -p "$APP_NAME.app/Contents/Resources"

# Generate app icon if it doesn't exist
if [ ! -f "AppIcon.icns" ]; then
    echo "Generating app icon..."
    swift generate_icon.swift
fi

# Copy app icon
cp AppIcon.icns "$APP_NAME.app/Contents/Resources/"

# Compile SwiftUI app
swiftc -O \
    -parse-as-library \
    -target arm64-apple-macos14.0 \
    -framework SwiftUI \
    -framework AppKit \
    -framework UniformTypeIdentifiers \
    -framework Foundation \
    LUTCompressorApp.swift \
    -o "$APP_NAME.app/Contents/MacOS/LUT Compressor"

# Copy Metal processor into app bundle
cp metal_lut_processor "$APP_NAME.app/Contents/MacOS/"
cp default.metallib "$APP_NAME.app/Contents/MacOS/"

# Create Info.plist
cat > "$APP_NAME.app/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>LUT Compressor</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © 2024</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.video</string>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeExtensions</key>
            <array>
                <string>mov</string>
                <string>mp4</string>
                <string>mxf</string>
            </array>
            <key>CFBundleTypeName</key>
            <string>Video File</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
        </dict>
    </array>
</dict>
</plist>
EOF

# Create icon (using SF Symbol as placeholder)
# You can replace this with a custom icon later
echo "✓ App bundle created"

# Make executable
chmod +x "$APP_NAME.app/Contents/MacOS/LUT Compressor"
chmod +x "$APP_NAME.app/Contents/MacOS/metal_lut_processor"

echo ""
echo "✓ Build complete!"
echo ""
echo "App created: $APP_NAME.app"
echo ""
echo "To run:"
echo "  open '$APP_NAME.app'"
echo ""
echo "To install:"
echo "  cp -r '$APP_NAME.app' /Applications/"
echo ""
