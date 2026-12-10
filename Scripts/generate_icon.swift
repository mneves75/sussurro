#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Generates a crisp native macOS 26/27 Liquid Glass inspired app iconset and .icns for Sussurro.
guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output-iconset-dir>\n", stderr)
    exit(2)
}

let outDir = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

func renderIcon(size: Int) -> CGImage {
    let s = CGFloat(size)
    let cs = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // macOS squircle inset (approx 10% margin on 1024px)
    let pad = s * 0.098
    let rect = CGRect(x: pad, y: pad, width: s - 2 * pad, height: s - 2 * pad)
    let radius = rect.width * 0.2237
    let squircle = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Soft ambient shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.018), blur: s * 0.035, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.35))
    ctx.addPath(squircle)
    ctx.setFillColor(CGColor(red: 0.08, green: 0.09, blue: 0.13, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle for rich deep indigo/slate glass gradient
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    let bgColors = [
        CGColor(red: 0.11, green: 0.14, blue: 0.22, alpha: 1.0),
        CGColor(red: 0.06, green: 0.08, blue: 0.13, alpha: 1.0),
    ] as CFArray
    let bgGrad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        bgGrad,
        start: CGPoint(x: rect.midX, y: rect.maxY),
        end: CGPoint(x: rect.midX, y: rect.minY),
        options: []
    )

    // Subtle top specular highlight
    let glowColors = [
        CGColor(red: 0.35, green: 0.62, blue: 1.0, alpha: 0.24),
        CGColor(red: 0.35, green: 0.62, blue: 1.0, alpha: 0.0),
    ] as CFArray
    let glowGrad = CGGradient(colorsSpace: cs, colors: glowColors, locations: [0.0, 1.0])!
    ctx.drawRadialGradient(
        glowGrad,
        startCenter: CGPoint(x: rect.midX, y: rect.maxY - rect.height * 0.12),
        startRadius: 0,
        endCenter: CGPoint(x: rect.midX, y: rect.maxY - rect.height * 0.12),
        endRadius: rect.width * 0.72,
        options: []
    )

    // Acoustic waveform bars (7 symmetrical rounded capsules)
    let heights: [CGFloat] = [0.16, 0.30, 0.46, 0.56, 0.42, 0.26, 0.14]
    let barWidth = rect.width * 0.064
    let gap = rect.width * 0.045
    let totalW = CGFloat(heights.count) * barWidth + CGFloat(heights.count - 1) * gap
    let startX = rect.midX - totalW / 2.0

    for (idx, hFactor) in heights.enumerated() {
        let barH = rect.height * hFactor
        let x = startX + CGFloat(idx) * (barWidth + gap)
        let y = rect.midY - barH / 2.0
        let barRect = CGRect(x: x, y: y, width: barWidth, height: barH)
        let barPath = CGPath(roundedRect: barRect, cornerWidth: barWidth / 2.0, cornerHeight: barWidth / 2.0, transform: nil)

        ctx.saveGState()
        ctx.addPath(barPath)
        ctx.clip()

        let barColors: CFArray
        if idx == 3 {
            // Center focal bar with warm coral-rose accent
            barColors = [
                CGColor(red: 1.0, green: 0.46, blue: 0.42, alpha: 1.0),
                CGColor(red: 0.94, green: 0.26, blue: 0.36, alpha: 1.0),
            ] as CFArray
        } else {
            barColors = [
                CGColor(red: 0.95, green: 0.97, blue: 1.0, alpha: 0.96),
                CGColor(red: 0.70, green: 0.82, blue: 0.98, alpha: 0.90),
            ] as CFArray
        }
        let barGrad = CGGradient(colorsSpace: cs, colors: barColors, locations: [0.0, 1.0])!
        ctx.drawLinearGradient(
            barGrad,
            start: CGPoint(x: barRect.midX, y: barRect.maxY),
            end: CGPoint(x: barRect.midX, y: barRect.minY),
            options: []
        )
        ctx.restoreGState()
    }

    ctx.restoreGState()

    // Crisp Liquid Glass outer rim
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.setLineWidth(max(1.0, s * 0.008))
    ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.28))
    ctx.strokePath()
    ctx.restoreGState()

    return ctx.makeImage()!
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (filename, px) in specs {
    let cgImage = renderIcon(size: px)
    let rep = NSBitmapImageRep(cgImage: cgImage)
    rep.size = NSSize(width: px, height: px)
    let png = rep.representation(using: .png, properties: [:])!
    try png.write(to: outDir.appendingPathComponent(filename))
}
print("Generated iconset at \(outDir.path)")
