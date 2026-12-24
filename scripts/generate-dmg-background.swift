#!/usr/bin/env swift
// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

// Draws the background of the Mac installer's window: scripts/dmg/background.tiff, for normal and Retina screens.
//
// The window looks into the shield of the app icon: its face, the laurel round the two icons and an arrow from Aspis
// to Applications. It has no words, because Aspis speaks seven languages. Finder writes the names of the icons in
// black or, in the dark appearance, in white, over the same picture. So the picture keeps a middle tone behind them,
// and this script stops if either is hard to read.
//
// Usage, from the repository's root:
//   swift scripts/generate-dmg-background.swift
//   swift scripts/generate-dmg-background.swift --mockup FOLDER PATH/TO/Aspis.app
//       also draws the window as Finder shows it, light and dark, for a look without a disk image
//
// Size of the window and places of the icons are in scripts/dmg/window.json. After changing them, also run
// scripts/dmg/make-layout.py.

import AppKit
import UniformTypeIdentifiers

struct Window: Decodable {
    let width, height, titleBar, iconSize, textSize: Double
    let app, applications: [Double]
}

let folder = URL(fileURLWithPath: "scripts/dmg", isDirectory: true)
let drawings = URL(fileURLWithPath: "Aspis/AppIcon.icon/Assets", isDirectory: true)
let window = try JSONDecoder().decode(Window.self, from: Data(contentsOf: folder.appendingPathComponent("window.json")))
let app = CGPoint(x: window.app[0], y: window.app[1])
let applications = CGPoint(x: window.applications[0], y: window.applications[1])
/// Higher than the window, because the title bar is not equally high in all versions of macOS.
let size = CGSize(width: window.width, height: window.height + 40)

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("\(message)\n".utf8))
    exit(1)
}

func color(_ hex: Int, _ alpha: Double = 1) -> CGColor {
    CGColor(srgbRed: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, alpha: alpha)
}

func gradient(_ colors: [CGColor]) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: nil)!
}

// Teal, the first palette in generate-app-icon.swift.
let face = (top: 0x229C8E, bottom: 0x127B6F), dome = 0x4CCBB9, metal = (top: 0xFFFFFF, bottom: 0xDCEFEB), ink = 0x073A35

/// macOS tells the normal and the Retina picture apart by their dots per inch.
func save(_ image: CGImage, _ type: UTType, scale: Double, to file: URL) {
    let properties = [kCGImagePropertyDPIWidth: 72 * scale, kCGImagePropertyDPIHeight: 72 * scale,
                      kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFCompression: 5]] as [CFString: Any] // 5 is LZW.
    guard let destination = CGImageDestinationCreateWithURL(file as CFURL, type.identifier as CFString, 1, nil) else { fail("Cannot write \(file.path)") }
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { fail("Cannot write \(file.path)") }
}

/// Draws in points from the top left corner, as Finder counts.
func bitmap(_ size: CGSize, scale: Double, _ draw: (CGContext) -> Void) -> CGImage {
    let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.translateBy(x: 0, y: size.height * scale)
    context.scaleBy(x: scale, y: -scale)
    context.interpolationQuality = .high
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
    draw(context)
    return context.makeImage()!
}

func drawBackground(_ context: CGContext) {
    let middle = CGPoint(x: (app.x + applications.x) / 2, y: app.y)
    context.drawLinearGradient(gradient([color(face.top), color(face.bottom)]), start: .zero, end: CGPoint(x: 0, y: window.height * 0.95),
                               options: .drawsAfterEndLocation)
    let glow = [0.20, 0.17, 0.10, 0.03, 0].map { color(dome, $0) } // Fades out softly, so that it has no edge.
    context.drawRadialGradient(gradient(glow), startCenter: middle, startRadius: 0, endCenter: middle, endRadius: 170, options: [])

    // The icon's laurel, so large that its leaves stay clear of the icons and their names. The canvas is 1024 wide.
    let side = 1024 * 1.46
    let shield = CGRect(x: middle.x - side / 2, y: middle.y - side / 2, width: side, height: side)
    for (name, opacity) in [("3-laurel-left", 0.11), ("3-laurel-right", 0.11), ("3-laurel-shade", 0.10)] {
        let drawing = NSImage(contentsOf: drawings.appendingPathComponent("\(name).svg"))!
        drawing.draw(in: shield, from: .zero, operation: .sourceOver, fraction: opacity, respectFlipped: true, hints: nil)
    }

    drawArrow(context, middle)
}

func drawArrow(_ context: CGContext, _ middle: CGPoint) {
    let length = 112.0, head = 27.0, thickness = 13.0
    let tip = CGPoint(x: middle.x + length / 2, y: middle.y), tail = CGPoint(x: middle.x - length / 2, y: middle.y)
    let arrow = CGMutablePath()
    arrow.move(to: tail)
    arrow.addLine(to: tip)
    arrow.move(to: CGPoint(x: tip.x - head, y: tip.y - head))
    arrow.addLine(to: tip)
    arrow.addLine(to: CGPoint(x: tip.x - head, y: tip.y + head))
    let outline = arrow.copy(strokingWithWidth: thickness, lineCap: .round, lineJoin: .round, miterLimit: 1)

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -2 * context.ctm.a), blur: 7 * context.ctm.a, color: color(ink, 0.45))
    context.beginTransparencyLayer(auxiliaryInfo: nil)
    context.addPath(outline)
    context.clip()
    context.drawLinearGradient(gradient([color(metal.top), color(metal.bottom)]), start: CGPoint(x: 0, y: middle.y - head),
                               end: CGPoint(x: 0, y: middle.y + head), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    // It grows out of nothing on the side of Aspis, which gives it a direction.
    context.setBlendMode(.destinationIn)
    context.drawLinearGradient(gradient([color(0, 0), color(0, 1)]), start: CGPoint(x: tail.x - thickness, y: 0),
                               end: CGPoint(x: middle.x + 10, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    context.endTransparencyLayer()
    context.restoreGState()
}

/// Where Finder writes the name under an icon.
func nameArea(_ icon: CGPoint) -> CGRect {
    CGRect(x: icon.x - 60, y: icon.y + window.iconSize / 2 + 2, width: 120, height: 24)
}

/// The lowest contrast of black and of white text in an area, as the accessibility guidelines (WCAG) count it.
func contrast(_ image: CGImage, _ area: CGRect) -> (black: Double, white: Double) {
    let picture = NSBitmapImageRep(cgImage: image)
    var darkest = 1.0, lightest = 0.0
    let scale = Double(picture.pixelsWide) / size.width
    for y in Int(area.minY * scale)..<Int(area.maxY * scale) {
        for x in Int(area.minX * scale)..<Int(area.maxX * scale) {
            var parts = [0, 0, 0, 0]
            picture.getPixel(&parts, atX: x, y: y)
            let light = parts.prefix(3).map { Double($0) / 255 }.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            let luminance = 0.2126 * light[0] + 0.7152 * light[1] + 0.0722 * light[2]
            darkest = min(darkest, luminance)
            lightest = max(lightest, luminance)
        }
    }
    return ((darkest + 0.05) / 0.05, 1.05 / (lightest + 0.05))
}

func run(_ tool: String, _ arguments: [String]) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    process.standardOutput = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { fail("\(tool) failed") }
}

let pictures = [1.0, 2.0].map { bitmap(size, scale: $0, drawBackground) }
for (name, icon) in [("Aspis", app), ("Applications", applications)] {
    let (black, white) = contrast(pictures[1], nameArea(icon))
    print(String(format: "%@: contrast %.2f in black, %.2f in white", name, black, white))
    guard min(black, white) >= 4 else { fail("The name \(name) would be hard to read. Choose a tone nearer to the middle.") }
}

let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
// Without "@2x" in its name, tiffutil marks the second picture as twice as large instead of twice as sharp.
let parts = ["background.tiff", "background@2x.tiff"].map(temporary.appendingPathComponent)
save(pictures[0], .tiff, scale: 1, to: parts[0])
save(pictures[1], .tiff, scale: 2, to: parts[1])
try run("/usr/bin/tiffutil", ["-cathidpicheck"] + parts.map(\.path) + ["-out", folder.appendingPathComponent("background.tiff").path])
try FileManager.default.removeItem(at: temporary)
let written = NSImage(contentsOf: folder.appendingPathComponent("background.tiff"))!.representations.map(\.size)
guard written == [size, size] else { fail("The picture for Retina screens would show at the wrong size: \(written)") }
print("Wrote \(folder.path)/background.tiff")

// MARK: - Mock-up

guard let option = CommandLine.arguments.firstIndex(of: "--mockup"), CommandLine.arguments.count > option + 2 else { exit(0) }
let output = URL(fileURLWithPath: CommandLine.arguments[option + 1], isDirectory: true)
let icons = [("Aspis", app, NSWorkspace.shared.icon(forFile: CommandLine.arguments[option + 2])),
             ("Applications", applications, NSWorkspace.shared.icon(forFile: "/Applications"))]
let background = NSImage(contentsOf: folder.appendingPathComponent("background.tiff"))!

for (scale, dark) in [(1.0, false), (1.0, true), (2.0, false), (2.0, true)] {
    let margin = 24.0, bar = window.titleBar
    let whole = CGSize(width: window.width + 2 * margin, height: window.height + bar + 2 * margin)
    let picture = bitmap(whole, scale: scale) { context in
        context.setFillColor(color(dark ? 0x2A2A2E : 0xC9CDD3))
        context.fill(CGRect(origin: .zero, size: whole))
        let frame = CGRect(x: margin, y: margin, width: window.width, height: window.height + bar)
        let corners = CGPath(roundedRect: frame, cornerWidth: 14, cornerHeight: 14, transform: nil)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -6 * scale), blur: 16 * scale, color: color(0, 0.4))
        context.addPath(corners)
        context.setFillColor(color(dark ? 0x323234 : 0xF6F6F6))
        context.fillPath()
        context.restoreGState()
        context.addPath(corners)
        context.clip()
        for (index, light) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() {
            context.setFillColor(color(light))
            context.fillEllipse(in: CGRect(x: frame.minX + 12 + 20 * Double(index), y: frame.minY + bar / 2 - 6, width: 12, height: 12))
        }
        func write(_ text: String, _ font: NSFont, _ center: Double, _ y: Double) {
            let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: dark ? NSColor.white : .black])
            string.draw(at: CGPoint(x: center - string.size().width / 2, y: y))
        }
        write("Aspis", .boldSystemFont(ofSize: 13), frame.midX, frame.minY + bar / 2 - 8)
        context.translateBy(x: frame.minX, y: frame.minY + bar)
        context.clip(to: CGRect(x: 0, y: 0, width: window.width, height: window.height))
        background.draw(in: CGRect(origin: .zero, size: size), from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        for (name, place, icon) in icons {
            let half = window.iconSize / 2
            icon.draw(in: CGRect(x: place.x - half, y: place.y - half, width: 2 * half, height: 2 * half), from: .zero,
                      operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            write(name, .systemFont(ofSize: window.textSize), place.x, place.y + half + 5)
        }
    }
    let file = output.appendingPathComponent("mockup-\(dark ? "dark" : "light")@\(Int(scale))x.png")
    save(picture, .png, scale: scale, to: file)
    print("Wrote \(file.path)")
}
