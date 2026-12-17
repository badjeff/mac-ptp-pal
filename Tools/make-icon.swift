#!/usr/bin/env swift

// Copyright (c) 2026 badjeff
// SPDX-License-Identifier: MIT
//
// Renders the app icon from the `rectangle.and.hand.point.up.left.fill`
// SF Symbol — a touchpad rectangle with a fingertip, matching the menu
// bar icon. No asset catalogue is needed.

import AppKit
import Foundation

private let sizes: [(px: Int, scale: Int)] = [
    (16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2),
    (512, 1), (512, 2),
]

private let canvasSize = 1024.0

private func colour(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> NSColor {
    NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
}

private let backgroundTop = colour(36, 132, 168)
private let backgroundBottom = colour(14, 46, 74)
private let glowColour = colour(96, 210, 230, 0.30)
private let rimColour = colour(255, 255, 255, 0.12)
private let symbolColour = colour(255, 255, 255)

private let touchpadSymbol: NSImage = {
    let configuration = NSImage.SymbolConfiguration(pointSize: 860, weight: .regular, scale: .large)
        .applying(NSImage.SymbolConfiguration(paletteColors: [symbolColour]))
    guard let image = NSImage(systemSymbolName: "rectangle.and.hand.point.up.left.fill",
                              accessibilityDescription: nil)?
        .withSymbolConfiguration(configuration) else {
        fatalError("The rectangle.and.hand.point.up.left.fill SF Symbol is required")
    }
    image.isTemplate = false
    return image
}()

func drawIcon(into ctx: CGContext, unitSize: CGFloat) {
    let u = unitSize / canvasSize

    func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(x: x * u, y: y * u, width: w * u, height: h * u)
    }

    let body = rect(48, 48, 928, 928)
    let bodyPath = CGPath(roundedRect: body, cornerWidth: 208 * u,
                          cornerHeight: 208 * u, transform: nil)

    ctx.saveGState()
    ctx.addPath(bodyPath)
    ctx.clip()

    let background = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                colors: [backgroundTop.cgColor, backgroundBottom.cgColor] as CFArray,
                                locations: [0, 1])!
    ctx.drawLinearGradient(background,
                           start: CGPoint(x: 0, y: body.maxY),
                           end: CGPoint(x: 0, y: body.minY),
                           options: [])

    let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                          colors: [glowColour.cgColor, colour(96, 210, 230, 0).cgColor] as CFArray,
                          locations: [0, 1])!
    let centre = CGPoint(x: unitSize / 2, y: unitSize * 0.55)
    ctx.drawRadialGradient(glow,
                           startCenter: centre, startRadius: 30 * u,
                           endCenter: centre, endRadius: 430 * u,
                           options: [])
    ctx.restoreGState()

    ctx.setStrokeColor(rimColour.cgColor)
    ctx.setLineWidth(4 * u)
    ctx.addPath(CGPath(roundedRect: rect(56, 56, 912, 912),
                       cornerWidth: 202 * u, cornerHeight: 202 * u, transform: nil))
    ctx.strokePath()

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -16 * u),
                  blur: 30 * u,
                  color: colour(0, 0, 0, 0.32).cgColor)
    touchpadSymbol.draw(in: rect(128, 224, 768, 576))
    ctx.restoreGState()
}

let outputDirectory = CommandLine.arguments.count > 1
    ? URL(fileURLWithPath: CommandLine.arguments[1])
    : URL(fileURLWithPath: FileManager.default.currentDirectoryPath)

let iconSetRoot = outputDirectory.appendingPathComponent("macPtpPal.iconset")
try? FileManager.default.removeItem(at: iconSetRoot)
try FileManager.default.createDirectory(at: iconSetRoot, withIntermediateDirectories: true)

for (px, scale) in sizes {
    let side = CGFloat(px * scale)
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(side), pixelsHigh: Int(side),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ) else { continue }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSColor.clear.setFill()
    NSRect(x: 0, y: 0, width: side, height: side).fill()

    if let ctx = NSGraphicsContext.current?.cgContext {
        ctx.interpolationQuality = .high
        ctx.scaleBy(x: side / canvasSize, y: side / canvasSize)
        drawIcon(into: ctx, unitSize: canvasSize)
    }
    NSGraphicsContext.restoreGraphicsState()

    guard let data = bitmap.representation(using: .png, properties: [:]) else { continue }
    let name = scale == 1 ? "icon_\(px)x\(px).png" : "icon_\(px)x\(px)@2x.png"
    try data.write(to: iconSetRoot.appendingPathComponent(name))
}

print("wrote \(iconSetRoot.path)")
