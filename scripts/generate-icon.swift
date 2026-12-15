import AppKit
import CoreGraphics
import Foundation

let size: CGFloat = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(
    data: nil,
    width: Int(size),
    height: Int(size),
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fputs("Failed to create graphics context\n", stderr)
    exit(1)
}

ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)

// Outer macOS icon canvas margin (Apple HIG squircle padding ~100px at 1024)
let inset: CGFloat = 96
let cardRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let cornerRadius: CGFloat = 188
let squirclePath = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

// Subtle drop shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 36, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.45))
ctx.addPath(squirclePath)
ctx.setFillColor(CGColor(red: 0.07, green: 0.08, blue: 0.10, alpha: 1))
ctx.fillPath()
ctx.restoreGState()

// Clip to squircle for internal gradients
ctx.saveGState()
ctx.addPath(squirclePath)
ctx.clip()

// Deep obsidian metallic gradient background
let bgColors = [
    CGColor(red: 0.13, green: 0.15, blue: 0.18, alpha: 1),
    CGColor(red: 0.06, green: 0.07, blue: 0.09, alpha: 1),
    CGColor(red: 0.03, green: 0.04, blue: 0.05, alpha: 1)
] as CFArray
let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0])!
ctx.drawLinearGradient(bgGrad, start: CGPoint(x: size / 2, y: cardRect.maxY), end: CGPoint(x: size / 2, y: cardRect.minY), options: [])

// Soft emerald-cyan ambient glow behind the pill
let glowCenter = CGPoint(x: size / 2, y: size / 2 - 20)
let glowColors = [
    CGColor(red: 0.25, green: 0.95, blue: 0.62, alpha: 0.26),
    CGColor(red: 0.18, green: 0.78, blue: 0.58, alpha: 0.08),
    CGColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.0)
] as CFArray
let glowGrad = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 0.45, 1.0])!
ctx.drawRadialGradient(glowGrad, startCenter: glowCenter, startRadius: 20, endCenter: glowCenter, endRadius: 360, options: [])

// Subtle top glass rim sheen
let sheenColors = [
    CGColor(red: 1, green: 1, blue: 1, alpha: 0.10),
    CGColor(red: 1, green: 1, blue: 1, alpha: 0.0)
] as CFArray
let sheenGrad = CGGradient(colorsSpace: colorSpace, colors: sheenColors, locations: [0.0, 1.0])!
ctx.drawLinearGradient(sheenGrad, start: CGPoint(x: size / 2, y: cardRect.maxY), end: CGPoint(x: size / 2, y: cardRect.maxY - 260), options: [])

// Inner dynamic island pill (black floating notch capsule)
let pillW: CGFloat = 580
let pillH: CGFloat = 176
let pillRect = CGRect(x: (size - pillW) / 2, y: (size - pillH) / 2 + 12, width: pillW, height: pillH)
let pillPath = CGPath(roundedRect: pillRect, cornerWidth: pillH / 2, cornerHeight: pillH / 2, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 32, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.75))
ctx.addPath(pillPath)
ctx.setFillColor(CGColor(red: 0.01, green: 0.01, blue: 0.015, alpha: 1))
ctx.fillPath()
ctx.restoreGState()

// Crisp metallic border on pill
ctx.addPath(pillPath)
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
ctx.setLineWidth(4)
ctx.strokePath()

// Glowing emerald status dot on left of pill
let dotCenter = CGPoint(x: pillRect.minX + 96, y: pillRect.midY)
let dotGlowColors = [
    CGColor(red: 0.37, green: 0.96, blue: 0.62, alpha: 0.55),
    CGColor(red: 0.37, green: 0.96, blue: 0.62, alpha: 0.0)
] as CFArray
let dotGlow = CGGradient(colorsSpace: colorSpace, colors: dotGlowColors, locations: [0.0, 1.0])!
ctx.drawRadialGradient(dotGlow, startCenter: dotCenter, startRadius: 10, endCenter: dotCenter, endRadius: 68, options: [])

ctx.setFillColor(CGColor(red: 0.42, green: 0.96, blue: 0.62, alpha: 1))
ctx.fillEllipse(in: CGRect(x: dotCenter.x - 24, y: dotCenter.y - 24, width: 48, height: 48))

// Stylized 5-bar waveform on right of pill
let barHeights: [CGFloat] = [34, 68, 92, 58, 30]
let barWidth: CGFloat = 15
let barGap: CGFloat = 14
let totalBarsW = CGFloat(barHeights.count) * barWidth + CGFloat(barHeights.count - 1) * barGap
let startX = pillRect.maxX - 72 - totalBarsW

ctx.setFillColor(CGColor(red: 0.42, green: 0.96, blue: 0.66, alpha: 0.96))
for (i, h) in barHeights.enumerated() {
    let x = startX + CGFloat(i) * (barWidth + barGap)
    let y = pillRect.midY - h / 2
    let rect = CGRect(x: x, y: y, width: barWidth, height: h)
    let path = CGPath(roundedRect: rect, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil)
    ctx.addPath(path)
    ctx.fillPath()
}

// Subtle bottom card hint strip underneath the pill (suggesting expandable activity card)
let subW: CGFloat = 340
let subH: CGFloat = 20
let subRect = CGRect(x: (size - subW) / 2, y: pillRect.minY - 64, width: subW, height: subH)
let subPath = CGPath(roundedRect: subRect, cornerWidth: 10, cornerHeight: 10, transform: nil)
ctx.addPath(subPath)
ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.10))
ctx.fillPath()

ctx.restoreGState()

// Crisp outer border highlight on squircle
ctx.addPath(squirclePath)
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.14))
ctx.setLineWidth(4)
ctx.strokePath()

guard let cgImage = ctx.makeImage() else {
    fputs("Failed to make image\n", stderr)
    exit(1)
}

let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon-1024.png"
let rep = NSBitmapImageRep(cgImage: cgImage)
guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(1)
}
try pngData.write(to: URL(fileURLWithPath: outputPath))
print("Generated icon PNG: \(outputPath)")
