#!/usr/bin/swift
import AppKit
import SwiftUI

// Generate app icon from SF Symbol
let symbolName = "waveform.circle.fill"
let sizes: [(Int, String)] = [
    (16, "16x16"),
    (32, "16x16@2x"),
    (32, "32x32"),
    (64, "32x32@2x"),
    (128, "128x128"),
    (256, "128x128@2x"),
    (256, "256x256"),
    (512, "256x256@2x"),
    (512, "512x512"),
    (1024, "512x512@2x")
]

// Create iconset directory
let iconsetPath = "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: iconsetPath, withIntermediateDirectories: true)

for (size, name) in sizes {
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()

    // Draw gradient background
    let gradient = NSGradient(colors: [
        NSColor(red: 0.0, green: 0.478, blue: 1.0, alpha: 1.0),  // Blue
        NSColor(red: 0.686, green: 0.322, blue: 0.871, alpha: 1.0)  // Purple
    ])!

    let path = NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: size, height: size),
                            xRadius: CGFloat(size) * 0.225,
                            yRadius: CGFloat(size) * 0.225)
    gradient.draw(in: path, angle: -45)

    // Draw SF Symbol
    let config = NSImage.SymbolConfiguration(pointSize: CGFloat(size) * 0.6, weight: .regular)
    if let symbolImage = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
        .withSymbolConfiguration(config) {

        let symbolSize = symbolImage.size
        let x = (CGFloat(size) - symbolSize.width) / 2
        let y = (CGFloat(size) - symbolSize.height) / 2

        // Draw white symbol
        NSColor.white.set()
        symbolImage.draw(at: NSPoint(x: x, y: y),
                        from: .zero,
                        operation: .sourceOver,
                        fraction: 1.0)
    }

    image.unlockFocus()

    // Save as PNG
    if let tiffData = image.tiffRepresentation,
       let bitmapImage = NSBitmapImageRep(data: tiffData),
       let pngData = bitmapImage.representation(using: .png, properties: [:]) {
        let filePath = "\(iconsetPath)/icon_\(name).png"
        try? pngData.write(to: URL(fileURLWithPath: filePath))
        print("✓ Generated \(filePath)")
    }
}

print("\n✓ Icon set created at \(iconsetPath)")
print("Converting to .icns format...")

// Convert to icns
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconsetPath]
try? task.run()
task.waitUntilExit()

if task.terminationStatus == 0 {
    print("✓ AppIcon.icns created successfully!")
} else {
    print("❌ Failed to create .icns file")
}
