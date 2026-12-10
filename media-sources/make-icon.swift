#!/usr/bin/env swift
// Draws the Plooperator app icon with CoreGraphics and writes every PNG the macOS icon set needs.
//
// Run it from the project folder:
//
//     swift media-sources/make-icon.swift
//
// It writes `media-sources/AppIcon-1024.png`, the ten PNGs in
// `Plooperator/Resources/Assets.xcassets/AppIcon.appiconset` and that folder's `Contents.json`.
//
// The artwork follows the macOS icon grid: a 1024-point canvas with an 824-point rounded square
// in the middle and a soft shadow below it. The rounded square is the top of a dark trackball
// seen from slightly in front: a glossy ball in a glowing blue ring, buttons around it and two
// knobs below. Every size is drawn on its own pixel grid, and small sizes leave out detail that
// would only blur.

import CoreGraphics
import Foundation
import ImageIO
import struct SwiftUI.RoundedRectangle
import UniformTypeIdentifiers

// MARK: - Geometry

/// Positions and sizes in points of the 1024-point master, with y pointing down.
enum Geometry {
    static let canvas: CGFloat = 1024
    /// The rounded square of the macOS icon grid. The margins around it stay transparent.
    static let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
    static let plateCornerRadius: CGFloat = 185.4

    /// Seen from slightly in front, circles on the top surface look this much shorter than wide.
    static let tilt: CGFloat = 0.93
    /// The top surface. The plate shows around it as a thin rim and below it as the front of the body.
    static let surface = CGRect(x: 110, y: 110, width: 804, height: 748)
    static let surfaceCornerRadius: CGFloat = 175

    static let ringCenter = CGPoint(x: 512, y: 444)
    /// Radius of the middle of the ring.
    static let ringRadius: CGFloat = 222
    static let ringWidth: CGFloat = 24
    static let ballCenter = CGPoint(x: 512, y: 442)
    static let ballRadius: CGFloat = 186

    static let knobCenters = [CGPoint(x: 372, y: 738), CGPoint(x: 652, y: 738)]
    static let knobRadius: CGFloat = 92
    /// How much of each knob's side shows below its top.
    static let knobSide: CGFloat = 20

    /// Width of the seams between the buttons.
    static let seam: CGFloat = 14
}

/// How much detail one output size can hold.
struct Detail {
    /// Width and height of the image, in pixels.
    let pixels: Int

    /// One pixel, in master points.
    var pixel: CGFloat { Geometry.canvas / CGFloat(pixels) }
    /// Whether to draw the buttons. Below 64 pixels their seams only add noise.
    var showsSeams: Bool { pixels >= 64 }
    /// Whether to draw the grip marks on the knobs.
    var showsGrip: Bool { pixels >= 256 }
    /// Whether to draw the highlights on the ball.
    var showsHighlights: Bool { pixels >= 32 }
    /// The ring stays at least about a pixel wide, so it still glows at 16 × 16.
    var ringWidth: CGFloat { max(Geometry.ringWidth, 1.3 * pixel) }
}

// MARK: - Shapes

/// A rounded rectangle with the continuous corners of the system's icon shape.
func roundedSquare(_ rect: CGRect, radius: CGFloat) -> CGPath {
    RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect).cgPath
}

func ellipse(_ center: CGPoint, _ radiusX: CGFloat, _ radiusY: CGFloat) -> CGPath {
    CGPath(ellipseIn: CGRect(x: center.x - radiusX, y: center.y - radiusY, width: radiusX * 2, height: radiusY * 2),
           transform: nil)
}

func circle(_ center: CGPoint, _ radius: CGFloat) -> CGPath {
    ellipse(center, radius, radius)
}

/// A circle lying on the top surface, as it looks from the viewing angle.
func flatCircle(_ center: CGPoint, _ radius: CGFloat) -> CGPath {
    ellipse(center, radius, radius * Geometry.tilt)
}

func polygon(_ points: [CGPoint]) -> CGPath {
    let path = CGMutablePath()
    path.addLines(between: points)
    path.closeSubpath()
    return path
}

func transformed(_ path: CGPath, _ transform: CGAffineTransform) -> CGPath {
    let result = CGMutablePath()
    result.addPath(path, transform: transform)
    return result
}

/// Rounds the outward corners of `path`: shrinks it by `radius`, then grows it back with round joins.
func rounded(_ path: CGPath, radius: CGFloat) -> CGPath {
    let core = path.subtracting(path.copy(strokingWithWidth: radius * 2, lineCap: .round, lineJoin: .round, miterLimit: 1))
    return core.union(core.copy(strokingWithWidth: radius * 2, lineCap: .round, lineJoin: .round, miterLimit: 1))
}

/// The six buttons around the ball, laid out as on the trackball: two small ones above the ball,
/// a tall one on each upper side and one beside each lower half, clear of the ring and the knobs.
func buttonOutlines() -> [CGPath] {
    let seam = Geometry.seam
    // The buttons keep a margin from the edge of the top, a seam's width from the ring and a
    // little more from the knobs and their recesses.
    let margin: CGFloat = 12
    let area = roundedSquare(Geometry.surface.insetBy(dx: margin, dy: margin),
                             radius: Geometry.surfaceCornerRadius - margin)
    var clearance = flatCircle(Geometry.ringCenter, Geometry.ringRadius + Geometry.ringWidth / 2 + seam)
    for center in Geometry.knobCenters {
        let base = CGPoint(x: center.x, y: center.y + Geometry.knobSide / 2)
        let gap = seam + 8
        clearance = clearance.union(ellipse(base, Geometry.knobRadius + gap,
                                            Geometry.knobRadius * Geometry.tilt + Geometry.knobSide / 2 + gap))
    }
    // The left half; the right half mirrors it. A slanted seam separates the tall upper button
    // from the small one above the ball, and the lower button ends beside the knob.
    let middle = Geometry.ringCenter.y
    func slant(_ y: CGFloat) -> CGFloat { 300 + (y - Geometry.surface.minY) * 0.22 }
    let lowerInnerEdge: CGFloat = 404
    let tall = polygon([CGPoint(x: 0, y: 0), CGPoint(x: slant(0) - seam / 2, y: 0),
                        CGPoint(x: slant(middle) - seam / 2, y: middle - seam / 2), CGPoint(x: 0, y: middle - seam / 2)])
    let small = polygon([CGPoint(x: slant(0) + seam / 2, y: 0), CGPoint(x: Geometry.canvas / 2 - seam / 2, y: 0),
                         CGPoint(x: Geometry.canvas / 2 - seam / 2, y: middle),
                         CGPoint(x: slant(middle) + seam / 2, y: middle)])
    let lower = polygon([CGPoint(x: 0, y: middle + seam / 2), CGPoint(x: lowerInnerEdge, y: middle + seam / 2),
                         CGPoint(x: lowerInnerEdge, y: Geometry.canvas), CGPoint(x: 0, y: Geometry.canvas)])
    let left = [tall, small, lower].map { rounded(area.intersection($0).subtracting(clearance), radius: 18) }
    let mirror = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: Geometry.canvas, ty: 0)
    return left + left.map { transformed($0, mirror) }
}

// MARK: - Colours

/// An sRGB colour from 0xRRGGBB.
func srgb(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// A gradient through colours at locations from 0 to 1.
func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let gradient = CGGradient(colorsSpace: space, colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))
    else { fatalError("Could not make a gradient") }
    return gradient
}

/// The colour of the ring: the trackball lights it blue on its base layer.
let ringBlue: UInt32 = 0x2F86FF

// MARK: - Canvas

/// A bitmap context set up for drawing in master points with y pointing down.
struct Canvas {
    let context: CGContext
    let detail: Detail

    init(context: CGContext, detail: Detail) {
        self.context = context
        self.detail = detail
        let scale = CGFloat(detail.pixels) / Geometry.canvas
        context.translateBy(x: 0, y: CGFloat(detail.pixels))
        context.scaleBy(x: scale, y: -scale)
    }

    /// Runs `body` and restores the graphics state afterwards.
    func isolated(_ body: () -> Void) {
        context.saveGState()
        body()
        context.restoreGState()
    }

    func clip(to path: CGPath) {
        context.addPath(path)
        context.clip()
    }

    func fill(_ path: CGPath, _ color: CGColor) {
        context.addPath(path)
        context.setFillColor(color)
        context.fillPath()
    }

    func stroke(_ path: CGPath, _ color: CGColor, width: CGFloat) {
        context.addPath(path)
        context.setStrokeColor(color)
        context.setLineWidth(width)
        context.strokePath()
    }

    /// Fills `path` with a gradient running from `start` to `end`.
    func fill(_ path: CGPath, _ gradient: CGGradient, from start: CGPoint, to end: CGPoint) {
        isolated {
            clip(to: path)
            context.drawLinearGradient(gradient, start: start, end: end,
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
    }

    /// Fills `path` with a gradient spreading from `focus` out to the circle around `center`.
    func fill(_ path: CGPath, _ gradient: CGGradient, focus: CGPoint, center: CGPoint, radius: CGFloat) {
        isolated {
            clip(to: path)
            context.drawRadialGradient(gradient, startCenter: focus, startRadius: 0, endCenter: center,
                                       endRadius: radius, options: [.drawsAfterEndLocation])
        }
    }

    /// Draws `body` as one layer with a shadow, or a glow when `offset` is 0. Sizes are in master points.
    func withShadow(offset: CGFloat, blur: CGFloat, color: CGColor, _ body: () -> Void) {
        isolated {
            setShadow(offset: CGSize(width: 0, height: offset), blur: blur, color: color)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            body()
            context.endTransparencyLayer()
        }
    }

    /// Draws only the shadow that `path` casts: the shape itself lands off the canvas, and its
    /// shadow is moved back. Sizes are in master points.
    func shadow(of path: CGPath, offset: CGFloat, blur: CGFloat, color: CGColor) {
        isolated {
            let away = Geometry.canvas * 2
            setShadow(offset: CGSize(width: -away, height: offset), blur: blur, color: color)
            fill(transformed(path, CGAffineTransform(translationX: away, y: 0)), srgb(0x000000))
        }
    }

    /// Draws `body` as one layer clipped to `path`, so the edge of `path` is antialiased once,
    /// however many shapes inside reach it.
    func layer(clippedTo path: CGPath, _ body: () -> Void) {
        isolated {
            clip(to: path)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            body()
            context.endTransparencyLayer()
        }
    }

    /// Sets a shadow given in master points with y pointing down. CoreGraphics wants pixels with
    /// y pointing up, whatever the current transform.
    private func setShadow(offset: CGSize, blur: CGFloat, color: CGColor) {
        let scale = CGFloat(detail.pixels) / Geometry.canvas
        context.setShadow(offset: CGSize(width: offset.width * scale, height: -offset.height * scale),
                          blur: blur * scale, color: color)
    }

    /// Runs `body` squashed vertically around `center`, so circles come out as circles on the top surface.
    func onSurface(around center: CGPoint, _ body: () -> Void) {
        isolated {
            context.translateBy(x: center.x, y: center.y)
            context.scaleBy(x: 1, y: Geometry.tilt)
            context.translateBy(x: -center.x, y: -center.y)
            body()
        }
    }
}

// MARK: - Artwork

/// Draws the icon, back to front.
struct Artwork {
    let canvas: Canvas
    var detail: Detail { canvas.detail }
    var context: CGContext { canvas.context }

    func draw() {
        let plate = roundedSquare(Geometry.plate, radius: Geometry.plateCornerRadius)
        // A soft shadow like the one under the system's own app icons.
        canvas.shadow(of: plate, offset: 11, blur: 36, color: srgb(0x000000, alpha: 0.2))
        canvas.layer(clippedTo: plate) {
            drawBody(in: plate)
            if detail.showsSeams { drawButtons() }
            for center in Geometry.knobCenters { drawKnob(at: center) }
            drawSocket()
            drawRingGlow()
            drawBall()
            drawRing()
            drawEdgeHighlight(of: plate)
        }
    }

    /// The body, seen as a thin rim around the top surface and as its front below it.
    private func drawBody(in plate: CGPath) {
        context.drawLinearGradient(gradient([(0, srgb(0x5A6069)), (0.05, srgb(0x3C4148)), (0.84, srgb(0x2A2D33)),
                                             (1, srgb(0x0F1013))]),
                                   start: CGPoint(x: 0, y: Geometry.plate.minY), end: CGPoint(x: 0, y: Geometry.plate.maxY),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])

        let surface = roundedSquare(Geometry.surface, radius: Geometry.surfaceCornerRadius)
        canvas.fill(surface, gradient([(0, srgb(0x363A41)), (1, srgb(0x26292E))]),
                    from: CGPoint(x: 0, y: Geometry.surface.minY), to: CGPoint(x: 0, y: Geometry.surface.maxY))
        // Light catches the edge between the top and the front.
        canvas.isolated {
            canvas.clip(to: plate.subtracting(surface))
            canvas.stroke(surface, srgb(0xFFFFFF, alpha: 0.16), width: max(5, detail.pixel))
        }
    }

    private func drawButtons() {
        let top = CGPoint(x: 0, y: Geometry.surface.minY)
        let bottom = CGPoint(x: 0, y: Geometry.surface.maxY)
        let fill = gradient([(0, srgb(0x40454D)), (1, srgb(0x2C2F35))])
        let everything = CGPath(rect: CGRect(x: -100, y: -100, width: 1224, height: 1224), transform: nil)
        for outline in buttonOutlines() {
            canvas.withShadow(offset: 3, blur: 8, color: srgb(0x000000, alpha: 0.55)) {
                canvas.fill(outline, fill, from: top, to: bottom)
            }
            // Light catches the top edge of each button.
            canvas.isolated {
                canvas.clip(to: outline)
                canvas.fill(everything.subtracting(transformed(outline, CGAffineTransform(translationX: 0, y: 3))),
                            srgb(0xFFFFFF, alpha: 0.10))
            }
        }
    }

    /// A knob in its recess. `center` is the middle of its top.
    private func drawKnob(at center: CGPoint) {
        let base = CGPoint(x: center.x, y: center.y + Geometry.knobSide)
        canvas.fill(flatCircle(base, Geometry.knobRadius + 10), srgb(0x0C0D10))
        drawKnobSide(at: center)
        drawKnobTop(at: center)
    }

    /// The part of the knob's side that shows below its top, shaded like a cylinder.
    private func drawKnobSide(at center: CGPoint) {
        let radius = Geometry.knobRadius, side = Geometry.knobSide
        let shape = flatCircle(CGPoint(x: center.x, y: center.y + side), radius)
            .union(CGPath(rect: CGRect(x: center.x - radius, y: center.y, width: radius * 2, height: side), transform: nil))
        canvas.fill(shape, gradient([(0, srgb(0x141518)), (0.32, srgb(0x4A4F57)), (0.7, srgb(0x26282D)),
                                     (1, srgb(0x111214))]),
                    from: CGPoint(x: center.x - radius, y: 0), to: CGPoint(x: center.x + radius, y: 0))
        guard detail.showsGrip else { return }
        canvas.isolated {
            canvas.clip(to: shape)
            let grooves = CGMutablePath()
            for step in 0..<36 {
                let angle = (CGFloat(step) + 0.5) / 36 * .pi
                let start = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius * Geometry.tilt)
                grooves.move(to: start)
                grooves.addLine(to: CGPoint(x: start.x, y: start.y + side))
            }
            canvas.stroke(grooves, srgb(0x000000, alpha: 0.35), width: 2.5)
        }
    }

    /// The top of the knob: brushed metal lit from the upper left, with a shallow dish in the middle.
    private func drawKnobTop(at center: CGPoint) {
        let radius = Geometry.knobRadius
        let top = flatCircle(center, radius)
        canvas.onSurface(around: center) {
            canvas.fill(circle(center, radius),
                        gradient([(0, srgb(0x8E949D)), (0.5, srgb(0x5A5F67)), (1, srgb(0x34373D))]),
                        focus: CGPoint(x: center.x - radius * 0.35, y: center.y - radius * 0.45),
                        center: center, radius: radius)
        }
        if detail.showsGrip {
            canvas.isolated {
                canvas.clip(to: top)
                let marks = CGMutablePath()
                for step in 0..<48 {
                    let angle = CGFloat(step) / 48 * 2 * .pi
                    marks.move(to: CGPoint(x: center.x + cos(angle) * radius * 0.8,
                                           y: center.y + sin(angle) * radius * 0.8 * Geometry.tilt))
                    marks.addLine(to: CGPoint(x: center.x + cos(angle) * radius,
                                              y: center.y + sin(angle) * radius * Geometry.tilt))
                }
                canvas.stroke(marks, srgb(0x000000, alpha: 0.28), width: 3)
            }
        }
        canvas.stroke(top, srgb(0xFFFFFF, alpha: 0.12), width: 2)
        // A shallow dish in the middle.
        canvas.onSurface(around: center) {
            canvas.fill(circle(center, radius * 0.42),
                        gradient([(0, srgb(0x33363C)), (1, srgb(0x5A5F67))]),
                        focus: CGPoint(x: center.x - radius * 0.1, y: center.y - radius * 0.15),
                        center: center, radius: radius * 0.42)
        }
    }

    /// The dark hole the ball sits in.
    private func drawSocket() {
        let center = Geometry.ringCenter
        let radius = Geometry.ringRadius - Geometry.ringWidth / 2 + 1
        canvas.onSurface(around: center) {
            canvas.fill(circle(center, radius),
                        gradient([(0, srgb(0x040506)), (0.8, srgb(0x07090D)), (1, srgb(0x0E2347))]),
                        focus: center, center: center, radius: radius)
        }
    }

    /// The ring as seen from the viewing angle.
    private var ringShape: CGPath {
        let width = detail.ringWidth
        return flatCircle(Geometry.ringCenter, Geometry.ringRadius + width / 2)
            .subtracting(flatCircle(Geometry.ringCenter, Geometry.ringRadius - width / 2))
    }

    /// The light the ring spills on its surroundings.
    private func drawRingGlow() {
        canvas.withShadow(offset: 0, blur: max(60, 2 * detail.pixel), color: srgb(ringBlue, alpha: 0.85)) {
            canvas.fill(ringShape, srgb(ringBlue))
        }
    }

    /// The ring itself: a light pipe, brightest along its middle.
    private func drawRing() {
        let center = Geometry.ringCenter, radius = Geometry.ringRadius, width = detail.ringWidth
        canvas.withShadow(offset: 0, blur: max(14, detail.pixel), color: srgb(ringBlue, alpha: 0.9)) {
            canvas.isolated {
                canvas.clip(to: ringShape)
                canvas.onSurface(around: center) {
                    context.drawRadialGradient(
                        gradient([(0, srgb(0x1C64F2)), (0.5, srgb(0xB4DAFF)), (1, srgb(0x1C64F2))]),
                        startCenter: center, startRadius: radius - width / 2,
                        endCenter: center, endRadius: radius + width / 2, options: [])
                }
            }
        }
    }

    /// A glossy white ball, lit from the upper left and tinted by the ring around its edge.
    private func drawBall() {
        let center = Geometry.ballCenter, radius = Geometry.ballRadius
        let ball = circle(center, radius)
        canvas.withShadow(offset: 6, blur: 18, color: srgb(0x000000, alpha: 0.6)) {
            canvas.fill(ball, gradient([(0, srgb(0xFFFFFF)), (0.25, srgb(0xF4F7FA)), (0.6, srgb(0xCCD4DF)),
                                        (0.85, srgb(0x8A97AA)), (1, srgb(0x5D6A7E))]),
                        focus: CGPoint(x: center.x - radius * 0.36, y: center.y - radius * 0.44),
                        center: center, radius: radius)
        }
        canvas.isolated {
            canvas.clip(to: ball)
            context.drawRadialGradient(gradient([(0, srgb(ringBlue, alpha: 0)), (1, srgb(ringBlue, alpha: 0.6))]),
                                       startCenter: center, startRadius: radius * 0.7,
                                       endCenter: center, endRadius: radius, options: [])
            guard detail.showsHighlights else { return }
            // A soft reflection of the room above, and a crisp highlight from the light.
            highlight(at: CGPoint(x: center.x - radius * 0.08, y: center.y - radius * 0.54), radius: radius * 0.7,
                      squash: 0.48, angle: -.pi / 14, alpha: 0.42, solid: 0.25)
            highlight(at: CGPoint(x: center.x - radius * 0.38, y: center.y - radius * 0.47), radius: radius * 0.2,
                      squash: 0.6, angle: -.pi / 5, alpha: 1, solid: 0.55)
        }
    }

    /// A white highlight, solid out to `solid` of its radius and then fading out, turned by `angle`
    /// and squashed vertically by `squash`.
    private func highlight(at center: CGPoint, radius: CGFloat, squash: CGFloat, angle: CGFloat, alpha: CGFloat,
                           solid: CGFloat) {
        canvas.isolated {
            context.translateBy(x: center.x, y: center.y)
            context.rotate(by: angle)
            context.scaleBy(x: 1, y: squash)
            context.drawRadialGradient(gradient([(0, srgb(0xFFFFFF, alpha: alpha)), (solid, srgb(0xFFFFFF, alpha: alpha * 0.85)),
                                                 (1, srgb(0xFFFFFF, alpha: 0))]),
                                       startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: radius, options: [])
        }
    }

    /// A faint light edge just inside the plate, so the dark icon stands out on dark backgrounds.
    private func drawEdgeHighlight(of plate: CGPath) {
        canvas.isolated {
            canvas.clip(to: plate.copy(strokingWithWidth: max(6, detail.pixel), lineCap: .round, lineJoin: .round,
                                       miterLimit: 1))
            context.drawLinearGradient(gradient([(0, srgb(0xFFFFFF, alpha: 0.3)), (1, srgb(0xFFFFFF, alpha: 0.08))]),
                                       start: CGPoint(x: 0, y: Geometry.plate.minY),
                                       end: CGPoint(x: 0, y: Geometry.plate.maxY), options: [])
        }
    }
}

// MARK: - Output

struct ScriptError: Error, CustomStringConvertible {
    let description: String
}

func renderIcon(pixels: Int) throws -> CGImage {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw ScriptError(description: "Could not make a \(pixels) × \(pixels) bitmap") }
    context.interpolationQuality = .high
    Artwork(canvas: Canvas(context: context, detail: Detail(pixels: pixels))).draw()
    guard let image = context.makeImage() else { throw ScriptError(description: "Could not render \(pixels) × \(pixels)") }
    return image
}

func writePNG(_ image: CGImage, to url: URL) throws {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw ScriptError(description: "Could not create \(url.path)") }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw ScriptError(description: "Could not write \(url.path)") }
}

/// One image of the app icon set: a size in points at a scale.
struct IconSlot {
    let points: Int
    let scale: Int

    var pixels: Int { points * scale }
    var filename: String { "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png" }

    static let all = [16, 32, 128, 256, 512].flatMap { points in [1, 2].map { IconSlot(points: points, scale: $0) } }
}

/// The set's `Contents.json`, laid out the way Xcode writes it.
func contentsJSON() -> String {
    let images = IconSlot.all.map { slot in
        """
            {
              "filename" : "\(slot.filename)",
              "idiom" : "mac",
              "scale" : "\(slot.scale)x",
              "size" : "\(slot.points)x\(slot.points)"
            }
        """
    }
    return """
    {
      "images" : [
    \(images.joined(separator: ",\n"))
      ],
      "info" : {
        "author" : "xcode",
        "version" : 1
      }
    }

    """
}

let mediaFolder = URL(fileURLWithPath: #filePath).standardizedFileURL.deletingLastPathComponent()
let iconSetFolder = mediaFolder.deletingLastPathComponent()
    .appending(path: "Plooperator/Resources/Assets.xcassets/AppIcon.appiconset", directoryHint: .isDirectory)

do {
    try FileManager.default.createDirectory(at: iconSetFolder, withIntermediateDirectories: true)
    var rendered: [Int: CGImage] = [:]
    func image(pixels: Int) throws -> CGImage {
        if let image = rendered[pixels] { return image }
        let image = try renderIcon(pixels: pixels)
        rendered[pixels] = image
        return image
    }
    for slot in IconSlot.all {
        try writePNG(image(pixels: slot.pixels), to: iconSetFolder.appending(path: slot.filename))
    }
    try writePNG(image(pixels: 1024), to: mediaFolder.appending(path: "AppIcon-1024.png"))
    try Data(contentsJSON().utf8).write(to: iconSetFolder.appending(path: "Contents.json"))
    print("Wrote \(mediaFolder.appending(path: "AppIcon-1024.png").path) and \(IconSlot.all.count) images in \(iconSetFolder.path)")
} catch {
    FileHandle.standardError.write(Data("make-icon: \(error)\n".utf8))
    exit(1)
}
