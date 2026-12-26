#!/bin/bash
# Erzeugt Resources/AppIcon.icns aus assets/logo.svg. Nur nötig, wenn sich das Logo ändert.
set -euo pipefail
cd "$(dirname "$0")/.."
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir "$WORK/AppIcon.iconset"
cat > "$WORK/main.swift" <<'S'
import AppKit
let svg = NSImage(contentsOfFile: CommandLine.arguments[1])!
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = size * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        // Bis 32 Pixel ohne den Rand des Logos: Sonst legt macOS dort einen grauen Rahmen um das Symbol.
        let zoom = px <= 32 ? 1024.0 / 824.0 : 1, side = Double(px) * zoom, offset = (Double(px) - side) / 2
        svg.draw(in: NSRect(x: offset, y: offset, width: side, height: side))
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2] + "/" + name))
    }
}
S
swiftc -o "$WORK/render" "$WORK/main.swift"
"$WORK/render" assets/logo.svg "$WORK/AppIcon.iconset"
iconutil -c icns "$WORK/AppIcon.iconset" -o Resources/AppIcon.icns
