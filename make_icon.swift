#!/usr/bin/env swift
// Renders the app icon (1024×1024 PNG) matching the in-app World Cup theme:
// a rounded-rect "squircle" with the same gradient and a soccer ball.
// Output: icon_1024.png next to this script. build_app.sh turns it into .icns.
import AppKit

let size = 1024.0
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
guard let ctx = NSGraphicsContext.current?.cgContext else { fatalError("no ctx") }

// macOS icon grid: art sits in ~82% of the canvas with rounded corners.
let inset = size * 0.09
let rect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let radius = rect.width * 0.225            // Apple's squircle-ish corner radius
let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
path.addClip()

// Same gradient as ContentView's backdrop (top-leading → bottom-trailing).
let grad = NSGradient(colors: [
    NSColor(srgbRed: 0.05, green: 0.10, blue: 0.30, alpha: 1),
    NSColor(srgbRed: 0.30, green: 0.05, blue: 0.22, alpha: 1),
])!
grad.draw(in: rect, angle: -45)

// Soccer ball, centered, sized to fill most of the tile.
let ball = "⚽️" as NSString
let para = NSMutableParagraphStyle(); para.alignment = .center
let attrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: size * 0.52),
    .paragraphStyle: para,
]
let bs = ball.size(withAttributes: attrs)
ball.draw(in: CGRect(x: (size - bs.width) / 2,
                     y: (size - bs.height) / 2 + size * 0.04,
                     width: bs.width, height: bs.height),
          withAttributes: attrs)

// "2026" label across the bottom.
let year = "2026" as NSString
let yattrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: size * 0.13, weight: .heavy),
    .foregroundColor: NSColor.white,
    .paragraphStyle: para,
]
let ys = year.size(withAttributes: yattrs)
year.draw(in: CGRect(x: (size - ys.width) / 2, y: inset + size * 0.04,
                     width: ys.width, height: ys.height),
          withAttributes: yattrs)

img.unlockFocus()

guard let tiff = img.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else { fatalError("encode failed") }
let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "icon_1024.png")
try! png.write(to: out)
print("wrote \(out.path)")
