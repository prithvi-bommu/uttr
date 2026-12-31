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
func pt(_ x: Double, _ y: Double) -> NSPoint { NSPoint(x: x, y: y) }
func line(_ a: NSPoint, _ b: NSPoint, _ w: Double, _ c: NSColor) { let p = NSBezierPath(); p.move(to: a); p.line(to: b); stroke(p, w, c) }
/// The word "uttr" with the two t's as microphones, the same shapes as the Mac
/// icon (Scripts/render-mac-icon.swift). `grille` is the background showing through.
func word(_ c: NSColor, grille: NSColor) {
    let shift = NSAffineTransform()
    shift.translateX(by: 0, yBy: -24) // centers the word vertically
    shift.concat()
    let u = NSBezierPath()
    u.move(to: pt(130, 550)); u.line(to: pt(130, 405))
    u.curve(to: pt(215, 315), controlPoint1: pt(130, 345), controlPoint2: pt(165, 315))
    u.curve(to: pt(300, 405), controlPoint1: pt(265, 315), controlPoint2: pt(300, 345))
    u.line(to: pt(300, 550))
    stroke(u, 60, c)
    for x in [432.0, 618.0] {
        let stem = NSBezierPath()
        stem.move(to: pt(x, 548)); stem.line(to: pt(x, 390))
        stem.curve(to: pt(x + 58, 315), controlPoint1: pt(x, 338), controlPoint2: pt(x + 22, 315))
        stroke(stem, 60, c)
        c.setFill()
        NSBezierPath(roundedRect: NSRect(x: x - 58, y: 568, width: 116, height: 196), xRadius: 58, yRadius: 58).fill()
        for y in [644.0, 692.0] { line(pt(x - 27, y), pt(x + 27, y), 18, grille) }
        line(pt(x - 68, 548), pt(x + 68, 548), 48, c)
    }
    let r = NSBezierPath()
    r.move(to: pt(790, 550)); r.line(to: pt(790, 315)); r.move(to: pt(790, 430))
    r.curve(to: pt(895, 546), controlPoint1: pt(795, 510), controlPoint2: pt(835, 556))
    stroke(r, 60, c)
}
let indigo = [rgb(0.49, 0.42, 0.93), rgb(0.29, 0.20, 0.59)], dark = [rgb(0.13, 0.11, 0.22), rgb(0.06, 0.05, 0.11)]
render("icon", bg: indigo, { word($0, grille: rgb(0.41, 0.33, 0.80)) }, fg: .white)
render("icon-dark", bg: dark, { word($0, grille: rgb(0.10, 0.09, 0.18)) }, fg: rgb(0.68, 0.62, 1))
render("icon-tinted", bg: [.black, .black], { word($0, grille: .black) }, fg: .white)
print("Wrote AppIcon to \(out)")
