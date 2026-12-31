#!/usr/bin/env swift
// Draws the 1024x1024 Mac app icon: the word "uttr" with the two t's as
// microphones, on a rounded square with a clear margin.
// Usage: swift Scripts/render-mac-icon.swift [output.png]
//
// Apple forbids SF Symbols, or anything confusingly like them, in app icons,
// so every shape is drawn here:
// https://developer.apple.com/design/human-interface-guidelines/sf-symbols

import AppKit

let outputPath = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "Design/AppIcon/uttr-icon-source.png"

let canvas = 1024.0
// Apple HIG: macOS icon artwork occupies ~824x824 centered on the 1024 canvas.
let artSize = 824.0
let margin = (canvas - artSize) / 2
let cornerRadius = 185.0 // approximates the macOS squircle

func rgb(_ red: Double, _ green: Double, _ blue: Double) -> NSColor {
    NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
}

func point(_ x: Double, _ y: Double) -> NSPoint { NSPoint(x: x, y: y) }

func stroke(_ path: NSBezierPath, width: Double, color: NSColor = .white) {
    path.lineWidth = width
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    color.setStroke()
    path.stroke()
}

func strokeLine(from start: NSPoint, to end: NSPoint, width: Double, color: NSColor = .white) {
    let path = NSBezierPath()
    path.move(to: start)
    path.line(to: end)
    stroke(path, width: width, color: color)
}

// An explicit bitmap keeps the output at 1024 pixels on Retina Macs too.
let context = CGContext(
    data: nil, width: Int(canvas), height: Int(canvas), bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
)!
NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)

let square = NSRect(x: margin, y: margin, width: artSize, height: artSize)
NSGradient(starting: rgb(0.49, 0.42, 0.93), ending: rgb(0.29, 0.20, 0.59))!
    .draw(in: NSBezierPath(roundedRect: square, xRadius: cornerRadius, yRadius: cornerRadius), angle: -90)

// The letters are laid out on a 1024 grid that maps onto the rounded square.
context.translateBy(x: margin, y: margin)
context.scaleBy(x: artSize / canvas, y: artSize / canvas)
context.translateBy(x: 0, y: -24) // centers the word vertically

let letterWidth = 60.0
let baseline = 315.0
let letterTop = 550.0

func drawU() {
    let path = NSBezierPath()
    path.move(to: point(130, letterTop))
    path.line(to: point(130, 405))
    path.curve(to: point(215, baseline), controlPoint1: point(130, 345), controlPoint2: point(165, baseline))
    path.curve(to: point(300, 405), controlPoint1: point(265, baseline), controlPoint2: point(300, 345))
    path.line(to: point(300, letterTop))
    stroke(path, width: letterWidth)
}

/// A t that is also a microphone: head with grille lines, collar as the bar.
func drawMicrophoneT(x: Double) {
    let collar = 548.0
    let stem = NSBezierPath()
    stem.move(to: point(x, collar))
    stem.line(to: point(x, 390))
    stem.curve(to: point(x + 58, baseline), controlPoint1: point(x, 338), controlPoint2: point(x + 22, baseline))
    stroke(stem, width: letterWidth)

    NSColor.white.setFill()
    NSBezierPath(roundedRect: NSRect(x: x - 58, y: 568, width: 116, height: 196), xRadius: 58, yRadius: 58).fill()
    for y in [644.0, 692.0] {
        strokeLine(from: point(x - 27, y), to: point(x + 27, y), width: 18, color: rgb(0.41, 0.33, 0.80))
    }
    strokeLine(from: point(x - 68, collar), to: point(x + 68, collar), width: 48)
}

func drawR() {
    let path = NSBezierPath()
    path.move(to: point(790, letterTop))
    path.line(to: point(790, baseline))
    path.move(to: point(790, 430))
    path.curve(to: point(895, 546), controlPoint1: point(795, 510), controlPoint2: point(835, 556))
    stroke(path, width: letterWidth)
}

drawU()
drawMicrophoneT(x: 432)
drawMicrophoneT(x: 618)
drawR()

let url = URL(fileURLWithPath: outputPath)
do {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
    try png.write(to: url)
    print("wrote \(outputPath) (\(Int(canvas))x\(Int(canvas)))")
} catch {
    fputs("error: \(error)\n", stderr)
    exit(1)
}
