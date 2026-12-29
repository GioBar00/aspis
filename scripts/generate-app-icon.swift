#!/usr/bin/env swift
// Copyright © 2026 Giovanni Barbiero. All rights reserved.
// This script contains the drawing of the Aspis icon and is not under the GPL. What you may do with it: ARTWORK.md
//
// Draws the Aspis icon and writes every file made from it:
//   Aspis/AppIcon*.icon                          Icon Composer documents, one per colour
//   Aspis/Assets.xcassets/IconPreview-*.imageset pictures for the colour picker in Settings
//   WebExtension/icons/                          Icons of Aspis: Extra: toolbar button, its panel, Safari's settings
//   Aspis/ShieldLaurel.json                      the wreath on the moving shield on the home screen
//
// A round Roman shield: a dark ground, the shield in the theme's colour with a light rim, a laurel wreath tied at
// the bottom, and a raised centre whose bar makes it a "blocked" sign. Light falls from above, so a part that stands
// higher is lighter than what is under it.
//
// Usage: swift scripts/generate-app-icon.swift [output-root]
// Needs Icon Composer's `ictool`, which comes with Xcode (made with 27.3). Edits made in Icon Composer are
// overwritten by the next run, so copy the values you want to keep into this file.

import AppKit

// MARK: - Colours

/// Colours from top to bottom. The dark appearance has its own ground and metal, and dims the rest.
struct Palette {
    typealias Tones = (top: String, bottom: String)
    let name: String
    let documentName: String
    let ground, darkGround: Tones
    /// The shield.
    let face: Tones
    /// The raised disc in the middle of the shield.
    let dome: Tones
    /// Rim, laurel and centre.
    let metal, darkMetal: Tones
    /// The bar and the shaded half of each leaf.
    let ink: String
}

let palettes = [
    Palette(name: "Teal", documentName: "AppIcon",
            ground: ("#125F57", "#062D29"), darkGround: ("#1C2C2A", "#0A1110"),
            face: ("#229C8E", "#127B6F"), dome: ("#4CCBB9", "#17897B"),
            metal: ("#FFFFFF", "#DCEFEB"), darkMetal: ("#B4EFE4", "#55C2B2"), ink: "#073A35"),
    Palette(name: "Bronze", documentName: "AppIcon-Bronze",
            ground: ("#66390F", "#2E1704"), darkGround: ("#2B2119", "#110C08"),
            face: ("#BD7A30", "#8F5016"), dome: ("#EDB46A", "#A8682A"),
            metal: ("#FFFFFF", "#FAE8CE"), darkMetal: ("#FFDCA6", "#CB8F45"), ink: "#42220A"),
    Palette(name: "Indigo", documentName: "AppIcon-Indigo",
            ground: ("#2E3494", "#13164F"), darkGround: ("#1D1F35", "#0B0C18"),
            face: ("#5B6AE6", "#3A44BE"), dome: ("#8E9BFF", "#4A55D2"),
            metal: ("#FFFFFF", "#E0E4FF"), darkMetal: ("#C3CAFF", "#7583F2"), ink: "#1A1D62"),
    Palette(name: "Crimson", documentName: "AppIcon-Crimson",
            ground: ("#64151A", "#2C0608"), darkGround: ("#2C1B1A", "#110909"),
            face: ("#D04036", "#A01F22"), dome: ("#EA6054", "#AD2428"),
            metal: ("#FFF3D6", "#EBC782"), darkMetal: ("#F6D596", "#BE8A42"), ink: "#4A0A0D"),
]

// MARK: - Shapes, on Icon Composer's 1024-point canvas

let center = 512.0
/// The laurel is measured in shield radii from the centre, y up.
let shieldRadius = 392.0
let faceRadius = 0.885
let domeRadius = 0.35
let bossRadius = 0.25

func circle(_ radius: Double) -> String {
    let r = radius * shieldRadius
    return "M\(center - r) \(center)a\(r) \(r) 0 1 0 \(2 * r) 0a\(r) \(r) 0 1 0 \(-2 * r) 0Z"
}

/// The centre, with the bar cut out.
func boss(_ radius: Double, barLength: Double = 0.70, barThickness: Double = 0.19) -> String {
    let r = radius * shieldRadius * barThickness, half = radius * shieldRadius * barLength - r
    return circle(radius)
        + "M\(center - half) \(center - r)h\(2 * half)a\(r) \(r) 0 0 1 0 \(2 * r)h\(-2 * half)a\(r) \(r) 0 0 1 0 \(-2 * r)Z"
}

struct Point {
    var x, y: Double
}

typealias Polygon = [Point]

func bezier(_ a: Point, _ b: Point, _ c: Point, _ d: Point, steps: Int) -> Polygon {
    (0...steps).map { step in
        let t = Double(step) / Double(steps), u = 1 - t
        let p = u * u * u, q = 3 * u * u * t, r = 3 * u * t * t, s = t * t * t
        return Point(x: p * a.x + q * b.x + r * c.x + s * d.x, y: p * a.y + q * b.y + r * c.y + s * d.y)
    }
}

func disc(_ radius: Double, y: Double) -> Polygon {
    (0..<60).map { step in
        let angle = Double(step) / 60 * 2 * .pi
        return Point(x: radius * cos(angle), y: y + radius * sin(angle))
    }
}

func mirrored(_ shapes: [Polygon]) -> [Polygon] { shapes.map { $0.map { Point(x: -$0.x, y: $0.y) } } }

/// Overlapping polygons join into one shape only if they all run the same way round.
func path(_ shapes: [Polygon]) -> String {
    shapes.map { shape in
        var area = 0.0
        for (p, q) in zip(shape, shape.dropFirst() + shape.prefix(1)) { area += p.x * q.y - q.x * p.y }
        let points = (area > 0 ? shape : shape.reversed()).map { p in
            String(format: "%.1f %.1f", center + shieldRadius * p.x, center - shieldRadius * p.y)
        }
        return "M" + points.joined(separator: "L") + "Z"
    }.joined()
}

/// A leaf folded along its middle. `shaded` is the half that looks away from the light.
struct Leaf {
    let outline, half, otherHalf: Polygon

    var shaded: Polygon {
        func light(_ shape: Polygon) -> Double {
            shape.reduce(0) { $0 - 0.45 * $1.x + 0.89 * $1.y } / Double(shape.count)
        }
        return light(half) < light(otherHalf) ? half : otherHalf
    }

    var mirror: Leaf {
        let shapes = mirrored([outline, half, otherHalf])
        return Leaf(outline: shapes[0], half: shapes[1], otherHalf: shapes[2])
    }
}

/// The left branch of the laurel. It is drawn as a straight garland, `s` along the stem from the bottom and `h` across
/// it towards the rim, and then wrapped round the shield. The wrapping keeps all angles, so the leaves bend with the
/// ring and stay evenly spaced.
enum Branch {
    static let pairs = 8
    static let margin = 0.122
    static let firstPair = 0.195, lastPair = 1.583
    static let leafLength = 0.2459, leafWidth = 0.0492, leafAngle = 35.0
    static let tipLength = 0.175
    static let gapAtTop = 0.075
    /// Halfway between dome and rim, in the sense of the wrapping.
    static let radius = ((domeRadius + margin) * (faceRadius - margin)).squareRoot()
    static let tip = .pi * radius - gapAtTop / 2 - tipLength
    static let tail = -0.03

    static func wrap(_ p: Point) -> Point {
        let r = radius * exp(p.y / radius), angle = p.x / radius
        return Point(x: -r * sin(angle), y: -r * cos(angle))
    }

    /// The stem dips towards the rim at the bottom, where the two branches cross.
    static func stemHeight(_ s: Double) -> Double {
        let dip = 0.047, reach = 0.07
        return s > 0 ? dip * exp(-s / reach) : dip * (1 - s / reach)
    }

    static let stem: Polygon = {
        let steps = 200, end = tip + 0.03
        var left: Polygon = [], right: Polygon = []
        for step in 0...steps {
            let s = tail + (end - tail) * Double(step) / Double(steps), h = stemHeight(s)
            let angle = atan2(stemHeight(s + 0.001) - stemHeight(s - 0.001), 0.002)
            let width = 0.0155 - 0.008 * (s - tail) / (tip - tail)
            left.append(wrap(Point(x: s - sin(angle) * width, y: h + cos(angle) * width)))
            right.append(wrap(Point(x: s + sin(angle) * width, y: h - cos(angle) * width)))
        }
        return left.reversed() + right
    }()

    /// `side` is 1 towards the rim and -1 towards the dome.
    static func leaf(at s: Double, side: Double, length: Double, width: Double, angle: Double, bend: Double) -> Leaf {
        let turn = angle * .pi / 180, k = -side * bend * length, w = width
        let start = Point(x: 0, y: 0), end = Point(x: length, y: 0)
        let middle = bezier(start, Point(x: length * 0.30, y: -k * 0.10), Point(x: length * 0.70, y: -k * 0.35), end, steps: 24)
        let upper = bezier(start, Point(x: length * 0.27, y: w * 1.12 - k * 0.10), Point(x: length * 0.66, y: w * 1.50 - k * 0.35), end, steps: 24)
        let lower = bezier(start, Point(x: length * 0.27, y: -w * 1.12 - k * 0.10), Point(x: length * 0.66, y: -w * 1.50 - k * 0.35), end, steps: 24)
        let h = stemHeight(s), c = cos(turn), q = sin(turn) * side
        func place(_ shape: Polygon) -> Polygon {
            shape.map { wrap(Point(x: s + $0.x * c - $0.y * q, y: h + $0.x * q + $0.y * c)) }
        }
        return Leaf(outline: place(upper + lower.reversed()), half: place(upper + middle.reversed()),
                    otherHalf: place(middle + lower.reversed()))
    }

    static let leaves: [Leaf] = {
        var all: [Leaf] = []
        for pair in 0..<pairs {
            let s = firstPair + (lastPair - firstPair) * Double(pair) / Double(pairs - 1)
            for side in [1.0, -1.0] {
                all.append(leaf(at: s, side: side, length: leafLength, width: leafWidth, angle: leafAngle, bend: 0.10))
            }
        }
        return all + [leaf(at: tip, side: 1, length: tipLength, width: tipLength * 0.196, angle: 0, bend: 0)]
    }()
}

/// Three small leaves and a bud that cover the crossing of the stems.
enum Tie {
    static let y = -0.640

    static func leaf(length: Double, width: Double, angle: Double, x: Double, y: Double) -> Leaf {
        let start = Point(x: 0, y: 0), end = Point(x: length, y: 0)
        let upper = bezier(start, Point(x: length * 0.27, y: width * 1.12), Point(x: length * 0.66, y: width * 1.2), end, steps: 24)
        let turn = angle * .pi / 180, c = cos(turn), q = sin(turn)
        func place(_ shape: Polygon) -> Polygon {
            shape.map { Point(x: x + $0.x * c - $0.y * q, y: Tie.y + y + $0.x * q + $0.y * c) }
        }
        let lower = upper.map { Point(x: $0.x, y: -$0.y) }
        return Leaf(outline: place(upper + lower.reversed()), half: place(upper), otherHalf: place(lower))
    }

    static let left = leaf(length: 0.149, width: 0.0383, angle: -150, x: -0.0256, y: -0.0057)
    static let right = leaf(length: 0.149, width: 0.0383, angle: -30, x: 0.0256, y: -0.0057)
    static let down = leaf(length: 0.1775, width: 0.044, angle: -90, x: 0, y: -0.0170)
    static let shapes = [left.outline, right.outline, down.outline, disc(0.0426, y: y + 0.0085)]
    static let shaded = [left.half, right.otherHalf, down.half]
}

let laurelLeft = path([Branch.stem] + Branch.leaves.map(\.outline))
let laurelRight = path(mirrored([Branch.stem] + Branch.leaves.map(\.outline)))
let laurelShade = path((Branch.leaves + Branch.leaves.map(\.mirror)).map(\.shaded))

struct Shape {
    let d: String
    var fill = "#FFFFFF"
    /// Cuts inner shapes out instead of joining them.
    var evenOdd = false
    var outline = 0.0
}

func svg(_ shapes: [Shape], viewBox: String = "0 0 1024 1024") -> String {
    let body = shapes.map { shape in
        "<path fill=\"\(shape.fill)\"" + (shape.evenOdd ? " fill-rule=\"evenodd\"" : "")
            + (shape.outline > 0 ? " stroke=\"\(shape.fill)\" stroke-width=\"\(shape.outline)\" stroke-linejoin=\"round\"" : "")
            + " d=\"\(shape.d)\"/>"
    }.joined()
    return "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"1024\" height=\"1024\" viewBox=\"\(viewBox)\">\(body)</svg>\n"
}

/// The drawings of an Icon Composer document. Icon Composer colours them.
let drawings: [(name: String, shape: Shape)] = [
    ("1-rim", Shape(d: circle(1))),
    ("1-face", Shape(d: circle(faceRadius))),
    ("2-dome", Shape(d: circle(domeRadius))),
    ("3-laurel-left", Shape(d: laurelLeft)),
    ("3-laurel-right", Shape(d: laurelRight)),
    ("3-laurel-shade", Shape(d: laurelShade)),
    // Keeps the stems away from the tie.
    ("3-tie-gap", Shape(d: path(Tie.shapes), outline: 12.5)),
    ("3-tie", Shape(d: path(Tie.shapes))),
    ("3-tie-shade", Shape(d: path(Tie.shaded))),
    ("4-bar", Shape(d: circle(bossRadius * 0.9))),
    ("4-boss", Shape(d: boss(bossRadius), evenOdd: true)),
]

// MARK: - Icon Composer documents

func color(_ hex: String, _ alpha: Double = 1) -> String {
    let value = Int(hex.dropFirst(), radix: 16)!
    let parts = [16, 8, 0].map { Double((value >> $0) & 0xFF) / 255 } + [alpha]
    return "srgb:" + parts.map { String(format: "%.5f", $0) }.joined(separator: ",")
}

/// `amount` 0 is `from`, 1 is `to`.
func mix(_ from: String, _ to: String, _ amount: Double) -> String {
    let a = Int(from.dropFirst(), radix: 16)!, b = Int(to.dropFirst(), radix: 16)!
    return "#" + [16, 8, 0].map { shift in
        let x = Double((a >> shift) & 0xFF), y = Double((b >> shift) & 0xFF)
        return String(format: "%02X", Int((x + (y - x) * amount).rounded()))
    }.joined()
}

func dimmed(_ tones: Palette.Tones, _ amount: Double) -> Palette.Tones {
    (mix(tones.top, "#000000", amount), mix(tones.bottom, "#000000", amount))
}

func solid(_ hex: String, _ alpha: Double = 1) -> [String: Any] { ["solid": color(hex, alpha)] }

func gradient(_ tones: Palette.Tones) -> [String: Any] {
    ["linear-gradient": [color(tones.top), color(tones.bottom)],
     "orientation": ["start": ["x": 0.5, "y": 0], "stop": ["x": 0.5, "y": 1]]]
}

func fills(light: [String: Any], dark: [String: Any]) -> [[String: Any]] {
    [["value": light], ["appearance": "dark", "value": dark]]
}

/// `gray` is the brightness in the tinted and clear looks, which the system colours itself.
func layer(_ name: String, light: [String: Any], dark: [String: Any], gray: Double, alpha: Double = 1,
           glass: Bool = true) -> [String: Any] {
    let tinted = ["solid": String(format: "gray:%.5f,%.5f", gray, alpha)]
    return ["name": name, "image-name": "\(name).svg", "glass": glass,
            "fill-specializations": fills(light: light, dark: dark) + [["appearance": "tinted", "value": tinted]]]
}

/// `depth` and `strength` are how much the edges bend the light like glass.
func group(_ name: String, _ layers: [[String: Any]], shadow: Double, depth: Double, strength: Double) -> [String: Any] {
    ["name": name, "layers": layers, "specular": true,
     "shadow": ["kind": "neutral", "opacity": shadow],
     "refractivity": ["enabled": true, "depth": depth, "strength": strength],
     "translucency": ["enabled": false, "value": 0]]
}

func iconDocument(_ p: Palette) -> [String: Any] {
    let metal = gradient(p.metal), darkMetal = gradient(p.darkMetal)
    let face = p.face, darkFace = dimmed(p.face, 0.20)
    // Same colour as the face where the tie is.
    let gap = (light: mix(face.top, face.bottom, 0.82), dark: mix(darkFace.top, darkFace.bottom, 0.82))
    return [
        "fill-specializations": fills(light: gradient(p.ground), dark: gradient(p.darkGround)),
        // Front to back.
        "groups": [
            group("Boss", [
                layer("4-boss", light: gradient(("#FFFFFF", p.metal.bottom)), dark: gradient((p.metal.top, p.darkMetal.top)), gray: 1),
                layer("4-bar", light: solid(p.ink), dark: solid(p.ink), gray: 0.12, glass: false),
            ], shadow: 1, depth: 1, strength: 0.8),
            group("Laurel", [
                layer("3-tie-shade", light: solid(p.ink, 0.24), dark: solid(p.ink, 0.32), gray: 0.1, alpha: 0.24, glass: false),
                layer("3-tie", light: metal, dark: darkMetal, gray: 1),
                layer("3-tie-gap", light: solid(gap.light), dark: solid(gap.dark), gray: 0.32, glass: false),
                layer("3-laurel-shade", light: solid(p.ink, 0.22), dark: solid(p.ink, 0.30), gray: 0.1, alpha: 0.22, glass: false),
                layer("3-laurel-right", light: metal, dark: darkMetal, gray: 1),
                layer("3-laurel-left", light: metal, dark: darkMetal, gray: 1),
            ], shadow: 0.45, depth: 0.7, strength: 0.5),
            group("Dome", [
                layer("2-dome", light: gradient(p.dome), dark: gradient(dimmed(p.dome, 0.10)), gray: 0.5),
            ], shadow: 1, depth: 1, strength: 0.9),
            group("Shield", [
                layer("1-face", light: gradient(face), dark: gradient(darkFace), gray: 0.32),
                layer("1-rim", light: metal, dark: darkMetal, gray: 1),
            ], shadow: 0.9, depth: 1, strength: 0.7),
        ],
        "supported-platforms": ["squares": "shared"],
    ]
}

// MARK: - Output

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1]
    : FileManager.default.currentDirectoryPath, isDirectory: true)
let files = FileManager.default

func write(_ data: Data, _ url: URL) throws {
    try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url)
}

func json(_ value: Any) throws -> Data {
    try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        + Data("\n".utf8)
}

func run(_ tool: String, _ arguments: [String]) throws -> String {
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    process.standardOutput = pipe
    try process.run()
    let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { fatalError("\(tool) failed: \(output)") }
    return output.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Draws an SVG as a PNG with a transparent background.
func png(_ source: String, size: Int) -> Data {
    let image = NSImage(data: Data(source.utf8))!
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                                  samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSGraphicsContext.current!.imageInterpolation = .high
    image.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}

/// The Mac's icon shape has a margin and a shadow, which Icon Composer leaves out.
func dockPicture(_ icon: URL, size: CGFloat) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                                  samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSGraphicsContext.current!.imageInterpolation = .high
    let shadow = NSShadow()
    shadow.shadowColor = .black.withAlphaComponent(0.3)
    shadow.shadowBlurRadius = size * 0.02
    shadow.shadowOffset = NSSize(width: 0, height: -size * 0.01)
    shadow.set()
    let margin = size * 100 / 1024
    NSImage(contentsOf: icon)!.draw(in: NSRect(x: 0, y: 0, width: size, height: size).insetBy(dx: margin, dy: margin))
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}

let developer = try run("/usr/bin/xcode-select", ["-p"])
let ictool = developer + "/../Applications/Icon Composer.app/Contents/Executables/ictool"

for palette in palettes {
    let document = root.appendingPathComponent("Aspis/\(palette.documentName).icon", isDirectory: true)
    if files.fileExists(atPath: document.path) { try files.removeItem(at: document) }
    try write(json(iconDocument(palette)), document.appendingPathComponent("icon.json"))
    for drawing in drawings {
        try write(Data(svg([drawing.shape]).utf8), document.appendingPathComponent("Assets/\(drawing.name).svg"))
    }

    // UIKit cannot load an alternate icon as an image, so the picker needs its own pictures.
    let preview = root.appendingPathComponent("Aspis/Assets.xcassets/IconPreview-\(palette.name).imageset", isDirectory: true)
    try files.createDirectory(at: preview, withIntermediateDirectories: true)
    var images: [[String: Any]] = []
    for (rendition, suffix) in [("Default", "light"), ("Dark", "dark")] {
        let file = "\(palette.name.lowercased())-\(suffix).png"
        _ = try run(ictool, [document.path, "--export-image", "--output-file", preview.appendingPathComponent(file).path,
                             "--platform", "iOS", "--rendition", rendition, "--width", "64", "--height", "64", "--scale", "3"])
        var entry: [String: Any] = ["filename": file, "idiom": "universal"] // With a scale of 3x, Xcode leaves it out on the Mac.
        if suffix == "dark" { entry["appearances"] = [["appearance": "luminosity", "value": "dark"]] }
        images.append(entry)
    }
    try write(json(["images": images, "info": ["author": "xcode", "version": 1]]), preview.appendingPathComponent("Contents.json"))

    // The Mac app shows these in the Dock. The first colour is the app's icon, which macOS draws itself.
    guard palette.documentName != "AppIcon" else { continue }
    for (rendition, suffix) in [("Default", "Light"), ("Dark", "Dark")] {
        let picture = root.appendingPathComponent("Aspis/Assets.xcassets/DockIcon-\(palette.name)-\(suffix).imageset", isDirectory: true)
        let export = files.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png")
        defer { try? files.removeItem(at: export) }
        _ = try run(ictool, [document.path, "--export-image", "--output-file", export.path,
                             "--platform", "macOS", "--rendition", rendition, "--width", "256", "--height", "256", "--scale", "2"])
        let file = "\(palette.name.lowercased())-\(suffix.lowercased()).png"
        try write(dockPicture(export, size: 512), picture.appendingPathComponent(file))
        try write(json(["images": [["filename": file, "idiom": "mac", "scale": "2x"]], "info": ["author": "xcode", "version": 1]]),
                  picture.appendingPathComponent("Contents.json"))
    }
}

// Safari draws these flat. The shield fills the canvas.
let icons = root.appendingPathComponent("WebExtension/icons", isDirectory: true)
let inset = center - shieldRadius - 8, side = 2 * (shieldRadius + 8)
let zoomed = "\(inset) \(inset) \(side) \(side)"
/// The leaves are too fine for a toolbar, so the small logo only has the rim and a larger centre.
func smallLogo(brand: String, light: String) -> String {
    svg([Shape(d: circle(1), fill: brand), Shape(d: circle(0.89) + circle(0.73), fill: light, evenOdd: true),
         Shape(d: boss(0.50, barThickness: 0.22), fill: light, evenOdd: true)], viewBox: zoomed)
}

// The button and its panel follow the theme.
for palette in palettes {
    let logo = smallLogo(brand: palette.face.bottom, light: palette.metal.top)
    for size in [48, 96] {
        try write(png(logo, size: size), icons.appendingPathComponent("\(palette.name.lowercased())-\(size).png"))
    }
}

// Safari's settings show one picture for all themes, so it has none of their colours.
/// With a little blue: Safari takes a picture without colour as a template and paints it in its own bright blue (`#525A66` was too pale for it).
let grey = "#4B5A70", darkGrey = "#2F353E", white = "#FFFFFF"
let largeLogo = svg([Shape(d: circle(1), fill: darkGrey), Shape(d: circle(0.97), fill: white),
                     Shape(d: circle(faceRadius), fill: grey), Shape(d: laurelLeft + laurelRight, fill: white),
                     Shape(d: path(Tie.shapes), fill: grey, outline: 12.5), Shape(d: path(Tie.shapes), fill: white),
                     Shape(d: circle(domeRadius), fill: darkGrey),
                     Shape(d: boss(bossRadius), fill: white, evenOdd: true)], viewBox: zoomed)
for size in [48, 96, 128, 256, 512] {
    let logo = size < 128 ? smallLogo(brand: grey, light: white) : largeLogo
    try write(png(logo, size: size), icons.appendingPathComponent("icon-\(size).png"))
}

// The logo as a symbol for the app's rows, in the format of Apple's SF Symbols. It has one colour, so only the rim and the centre.
/// - Parameter radius: Half as wide as the symbol, on the template's canvas.
func symbol(x: Double, y: Double, radius: Double) -> String {
    /// Holes run the other way round.
    func ring(_ share: Double, isHole: Bool = false) -> String {
        let r = radius * share, sweep = isHole ? 0 : 1
        return "M\(x) \(y - r)A\(r) \(r) 0 0 \(sweep) \(x) \(y + r)A\(r) \(r) 0 0 \(sweep) \(x) \(y - r)Z"
    }
    let half = radius * 0.24, r = radius * 0.095
    let bar = "M\(x - half) \(y - r)A\(r) \(r) 0 0 0 \(x - half) \(y + r)L\(x + half) \(y + r)A\(r) \(r) 0 0 0 \(x + half) \(y - r)Z"
    return ring(1) + ring(0.84, isHole: true) + ring(0.5) + bar
}

/// Small, medium and large, with the baseline of each on the template and the radius of Apple's own round symbols.
let symbolSizes = [("S", 696.0, 40.0), ("M", 1126.0, 50.5), ("L", 1556.0, 64.5)]
let capHeight = 70.459, symbolCenter = 1450.0
var guides = "", symbols = ""
for (name, baseline, radius) in symbolSizes {
    func line(_ id: String, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> String {
        "<line id=\"\(id)\" style=\"fill:none;stroke:#27AAE1;stroke-width:0.5;\" x1=\"\(x1)\" y1=\"\(y1)\" x2=\"\(x2)\" y2=\"\(y2)\"/>\n"
    }
    let left = symbolCenter - radius - 9, right = symbolCenter + radius + 9
    guides += line("Baseline-\(name)", 263, baseline, 3036, baseline) + line("Capline-\(name)", 263, baseline - capHeight, 3036, baseline - capHeight)
        + line("left-margin-Regular-\(name)", left, baseline - 95, left, baseline + 24)
        + line("right-margin-Regular-\(name)", right, baseline - 95, right, baseline + 24)
    symbols += "<g id=\"Regular-\(name)\"><path d=\"\(symbol(x: symbolCenter, y: baseline - capHeight / 2, radius: radius))\"/></g>\n"
}
let symbolSet = root.appendingPathComponent("Aspis/Assets.xcassets/aspis.symbolset", isDirectory: true)
try write(Data("""
    <?xml version="1.0" encoding="UTF-8"?>
    <svg version="1.1" xmlns="http://www.w3.org/2000/svg" width="3300" height="2200">
    <g id="Notes"><text id="template-version" style="stroke:none;fill:black;font-family:sans-serif;font-size:13;text-anchor:end;" transform="matrix(1 0 0 1 3036 1933)">Template v.3.0</text></g>
    <g id="Guides">
    \(guides)</g>
    <g id="Symbols">
    \(symbols)</g>
    </svg>

    """.utf8), symbolSet.appendingPathComponent("aspis.svg"))
try write(json(["symbols": [["filename": "aspis.svg", "idiom": "universal"]], "info": ["author": "xcode", "version": 1]]),
          symbolSet.appendingPathComponent("Contents.json"))

// The app draws the shield itself, so that it can tilt it. At that size a third of the points is enough.
func outline(_ shapes: [Polygon], every step: Int = 3) -> String {
    shapes.map { shape in
        stride(from: 0, to: shape.count, by: step).map { index in
            String(format: "%.3f %.3f", shape[index].x, -shape[index].y)
        }.joined(separator: " ")
    }.joined(separator: "|")
}

// Data and not Swift: everything compiled into Aspis is under the GPL, this drawing is not. The sizes and colours of the moving
// shield are in Packages/AspisCore/Sources/AspisCore/Shield/ShieldArt.swift. Change them there too, or a test fails.
try write(json([
    "branch": outline([Branch.stem], every: 5) + "|" + outline(Branch.leaves.map(\.outline)),
    "leafShade": outline((Branch.leaves + Branch.leaves.map(\.mirror)).map(\.shaded)),
    "tie": outline(Tie.shapes),
    "tieShade": outline(Tie.shaded),
]), root.appendingPathComponent("Aspis/ShieldLaurel.json"))
print("Wrote the icons to \(root.path)")
