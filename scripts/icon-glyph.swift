import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Extracts the light T from the icon master as a transparent 1024 px layer for
// Support/AppIcon.icon, and prints the tile and glyph colors for its icon.json.
// Built and run by scripts/icons.sh: icon-glyph <source.png> <out-glyph.png>
let args = CommandLine.arguments
let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil)!
let image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
let w = image.width, h = image.height
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func pixels(_ image: CGImage, _ w: Int, _ h: Int) -> [UInt8] {
    var data = [UInt8](repeating: 0, count: w * h * 4)
    let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    return data
}

let src = pixels(image, w, h)
func lum(_ i: Int) -> Double {
    let a = Double(src[i + 3]); guard a > 0 else { return 0 }
    return (0.2126 * Double(src[i]) + 0.7152 * Double(src[i + 1]) + 0.0722 * Double(src[i + 2])) / a
}

// Tile bounds: opaque pixels.
var minX = w, minY = h, maxX = 0, maxY = 0
for y in 0..<h { for x in 0..<w where src[(y * w + x) * 4 + 3] > 200 {
    minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
} }

// Average dark (tile) and light (glyph) colors over opaque pixels.
var dark = [0.0, 0.0, 0.0, 0.0], light = [0.0, 0.0, 0.0, 0.0]
for i in stride(from: 0, to: src.count, by: 4) where src[i + 3] >= 250 {
    let l = lum(i)
    if l < 0.25 { for c in 0..<3 { dark[c] += Double(src[i + c]) }; dark[3] += 1 }
    if l > 0.85 { for c in 0..<3 { light[c] += Double(src[i + c]) }; light[3] += 1 }
}
let darkRGB = (0..<3).map { dark[$0] / dark[3] / 255 }
let lightRGB = (0..<3).map { light[$0] / light[3] / 255 }
let darkL = 0.2126 * darkRGB[0] + 0.7152 * darkRGB[1] + 0.0722 * darkRGB[2]
let lightL = 0.2126 * lightRGB[0] + 0.7152 * lightRGB[1] + 0.0722 * lightRGB[2]
print("tile bounds x \(minX)...\(maxX) y \(minY)...\(maxY) of \(w)x\(h)")
print(String(format: "tile srgb:%.5f,%.5f,%.5f  glyph srgb:%.5f,%.5f,%.5f", darkRGB[0], darkRGB[1], darkRGB[2], lightRGB[0], lightRGB[1], lightRGB[2]))

// Glyph bounds (light opaque pixels), to center it.
var gMinX = w, gMinY = h, gMaxX = 0, gMaxY = 0
for y in 0..<h { for x in 0..<w where src[(y * w + x) * 4 + 3] >= 250 && lum((y * w + x) * 4) > 0.6 {
    gMinX = min(gMinX, x); gMaxX = max(gMaxX, x); gMinY = min(gMinY, y); gMaxY = max(gMaxY, y)
} }
print("glyph bounds x \(gMinX)...\(gMaxX) y \(gMinY)...\(gMaxY)")
// Square crop the size of the tile's longer side, centered on the glyph, scaled to 1024:
// the glyph keeps its size relative to the tile and is not distorted.
let side = max(maxX - minX + 1, maxY - minY + 1)
let centerX = (gMinX + gMaxX + 1) / 2, centerY = (gMinY + gMaxY + 1) / 2
let crop = image.cropping(to: CGRect(x: centerX - side / 2, y: centerY - side / 2, width: side, height: side))!
let size = 1024
var scaled = [UInt8](repeating: 0, count: size * size * 4)
let sctx = CGContext(data: &scaled, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                     space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
sctx.interpolationQuality = .high
sctx.draw(crop, in: CGRect(x: 0, y: 0, width: size, height: size))

// Glyph coverage from luminance between tile and glyph colors; transparent elsewhere.
var out = [UInt8](repeating: 0, count: size * size * 4)
for i in stride(from: 0, to: scaled.count, by: 4) {
    let a = Double(scaled[i + 3]); guard a > 0 else { continue }
    let l = (0.2126 * Double(scaled[i]) + 0.7152 * Double(scaled[i + 1]) + 0.0722 * Double(scaled[i + 2])) / a
    var coverage = (l - darkL) / (lightL - darkL)
    coverage = max(0, min(1, coverage)) * (a / 255)
    if coverage < 0.02 { continue }
    for c in 0..<3 { out[i + c] = UInt8((lightRGB[c] * coverage * 255).rounded()) }
    out[i + 3] = UInt8((coverage * 255).rounded())
}
let octx = CGContext(data: &out, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                     space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let glyph = octx.makeImage()!
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: args[2]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, glyph, nil)
CGImageDestinationFinalize(dest)
print("wrote \(args[2])")
