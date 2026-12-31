#!/usr/bin/env swift
// Draws the iPhone app icon: light, dark and tinted, 1024x1024, square because
// iOS rounds the corners itself.
// Usage: swift Scripts/render-ios-icon.swift
//
// Apple forbids SF Symbols, or anything confusingly like them, in app icons:
// https://developer.apple.com/design/human-interface-guidelines/sf-symbols

import AppKit

let out = "UttrMobile/App/Assets.xcassets/AppIcon.appiconset"
let S = 1024.0
func rgb(_ r: Double,_ g: Double,_ b: Double) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }
func render(_ name: String, bg: [NSColor], _ draw: (NSColor) -> Void, fg: NSColor) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGradient(colors: bg)!.draw(in: NSRect(x: 0, y: 0, width: S, height: S), angle: -90)
    draw(fg)
    NSGraphicsContext.current?.flushGraphics()
    // Apple rejects icons with an alpha channel.
    let c = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.draw(rep.cgImage!, in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
    try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
}
func stroke(_ p: NSBezierPath, _ w: Double, _ c: NSColor) { p.lineWidth = w; p.lineCapStyle = .round; c.setStroke(); p.stroke() }
/// Uttr's wave: one bright strand crossing a softer one.
func wave(_ c: NSColor, _ back: NSColor) {
    for (amp, color, w) in [(-150.0, back, 46.0), (215, c, 58)] {
        let p = NSBezierPath()
        for i in 0...600 {
            let t = Double(i) / 600, x = 172 + 680 * t
            let y = 512 + amp * pow(sin(.pi * t), 1.2) * cos((t - 0.5) * .pi * 3.4)
            i == 0 ? p.move(to: NSPoint(x: x, y: y)) : p.line(to: NSPoint(x: x, y: y))
        }
        p.lineJoinStyle = .round; stroke(p, w, color)
    }
}
let indigo = [rgb(0.49, 0.42, 0.93), rgb(0.29, 0.20, 0.59)], dark = [rgb(0.13, 0.11, 0.22), rgb(0.06, 0.05, 0.11)]
let soft = rgb(0.68, 0.62, 1)
render("icon", bg: indigo, { wave($0, rgb(0.64, 0.58, 0.96)) }, fg: .white)
render("icon-dark", bg: dark, { wave($0, rgb(0.36, 0.31, 0.60)) }, fg: soft)
render("icon-tinted", bg: [.black, .black], { wave($0, rgb(0.45, 0.45, 0.45)) }, fg: .white)
print("Wrote AppIcon to \(out)")
