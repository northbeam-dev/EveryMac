#!/usr/bin/env swift
import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output_png_path>\n", stderr)
    exit(1)
}

let outputPath = CommandLine.arguments[1]
let size = NSSize(width: 1024, height: 1024)

let image = NSImage(size: size)
image.lockFocus()

guard let ctx = NSGraphicsContext.current?.cgContext else {
    fputs("Failed to get CGContext\n", stderr)
    exit(1)
}

ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)

// Outer macOS icon padding & squircle-like rounded rect
let iconRect = CGRect(x: 96, y: 96, width: 832, height: 832)
let cornerRadius: CGFloat = 186
let bgPath = NSBezierPath(roundedRect: iconRect, xRadius: cornerRadius, yRadius: cornerRadius)

// Subtle outer shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 36, color: NSColor.black.withAlphaComponent(0.28).cgColor)
NSColor(calibratedRed: 0.08, green: 0.42, blue: 0.96, alpha: 1).setFill()
bgPath.fill()
ctx.restoreGState()

// Gradient fill inside rounded rect
ctx.saveGState()
bgPath.addClip()
let colors = [
    NSColor(calibratedRed: 0.06, green: 0.30, blue: 0.88, alpha: 1.0).cgColor,
    NSColor(calibratedRed: 0.10, green: 0.56, blue: 0.98, alpha: 1.0).cgColor,
    NSColor(calibratedRed: 0.20, green: 0.78, blue: 0.98, alpha: 1.0).cgColor
] as CFArray
let colorSpace = CGColorSpaceCreateDeviceRGB()
if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 0.55, 1.0]) {
    ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: 120, y: 120),
        end: CGPoint(x: 900, y: 900),
        options: []
    )
}

// Soft radial glow top-left
let glowColors = [
    NSColor.white.withAlphaComponent(0.24).cgColor,
    NSColor.white.withAlphaComponent(0.0).cgColor
] as CFArray
if let radial = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
    ctx.drawRadialGradient(
        radial,
        startCenter: CGPoint(x: 360, y: 760),
        startRadius: 20,
        endCenter: CGPoint(x: 360, y: 760),
        endRadius: 460,
        options: []
    )
}
ctx.restoreGState()

// Subtle glass rim highlight
NSColor.white.withAlphaComponent(0.22).setStroke()
bgPath.lineWidth = 6
bgPath.stroke()

// Magnifying glass ring + handle
let lensCenter = CGPoint(x: 468, y: 560)
let lensRadius: CGFloat = 190

// Drop shadow under lens
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 24, color: NSColor.black.withAlphaComponent(0.24).cgColor)

// Handle
let handlePath = NSBezierPath()
handlePath.lineWidth = 62
handlePath.lineCapStyle = .round
handlePath.move(to: CGPoint(x: lensCenter.x + 138, y: lensCenter.y - 138))
handlePath.line(to: CGPoint(x: lensCenter.x + 286, y: lensCenter.y - 286))
NSColor.white.setStroke()
handlePath.stroke()

// Lens glass fill
let lensRect = CGRect(
    x: lensCenter.x - lensRadius,
    y: lensCenter.y - lensRadius,
    width: lensRadius * 2,
    height: lensRadius * 2
)
let lensPath = NSBezierPath(ovalIn: lensRect)
NSColor.white.withAlphaComponent(0.18).setFill()
lensPath.fill()

// Lens white ring
lensPath.lineWidth = 48
NSColor.white.setStroke()
lensPath.stroke()
ctx.restoreGState()

// Lightning bolt inside lens (speed symbol)
let bolt = NSBezierPath()
bolt.move(to: CGPoint(x: lensCenter.x + 18, y: lensCenter.y + 106))
bolt.line(to: CGPoint(x: lensCenter.x - 66, y: lensCenter.y - 6))
bolt.line(to: CGPoint(x: lensCenter.x - 4, y: lensCenter.y - 6))
bolt.line(to: CGPoint(x: lensCenter.x - 24, y: lensCenter.y - 106))
bolt.line(to: CGPoint(x: lensCenter.x + 68, y: lensCenter.y + 14))
bolt.line(to: CGPoint(x: lensCenter.x + 6, y: lensCenter.y + 14))
bolt.close()

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 12, color: NSColor.black.withAlphaComponent(0.22).cgColor)
NSColor(calibratedRed: 1.0, green: 0.85, blue: 0.24, alpha: 1.0).setFill()
bolt.fill()
ctx.restoreGState()

image.unlockFocus()

guard let tiffData = image.tiffRepresentation,
      let bitmap = NSBitmapImageRep(data: tiffData),
      let pngData = bitmap.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(1)
}

try pngData.write(to: URL(fileURLWithPath: outputPath))
print("Generated icon PNG at \(outputPath)")
