import Foundation
import AppKit
import UniformTypeIdentifiers

// Cuts the countdown glyphs out of the supplied artwork and works out the
// font metrics needed to set them back down exactly as the design does.
//
// Digits come from the glyph strip (black type on opaque white). The colon
// is not in the strip, so it is cut from the active-timer page, where it is
// printed at the same size over the flat page background.
//
// Alpha is recovered from luminance against the known paper colour, so ink
// becomes opaque black, paper becomes fully transparent, and the
// anti-aliased edge survives as a real alpha ramp that composites over any
// background.
//
// Metrics are emitted in strip points (the strip's own size, where the
// digit cap height is 117.33pt). The app scales them per screen.

let STRIP_SCALE = 6.0          // strip was rendered at 6x
let PAGE_SCALE  = 3.0          // screen pages are rendered at 3x

struct Metric: Codable {
    let glyph: String
    let w: Double              // ink width, strip points
    let h: Double              // ink height, strip points
    let ascent: Double         // ink top above the baseline, strip points
    let offsetX: Double        // ink centre minus advance centre, strip points
}

func loadRGBA(_ path: String) -> (buf: [UInt8], w: Int, h: Int)? {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
    let w = cg.width, h = cg.height
    var buf = [UInt8](repeating: 0, count: w * h * 4)
    let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
    return (buf, w, h)
}

func lum(_ r: Int, _ g: Int, _ b: Int) -> Double {
    (Double(r) * 299 + Double(g) * 587 + Double(b) * 114) / 1000
}

func writePNG(_ pixels: inout [UInt8], _ w: Int, _ h: Int, to path: String) {
    let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    guard let img = ctx.makeImage(),
          let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL,
                                                     UTType.png.identifier as CFString, 1, nil) else { return }
    CGImageDestinationAddImage(dest, img, nil)
    CGImageDestinationFinalize(dest)
}

let args = CommandLine.arguments
guard args.count >= 4 else {
    print("usage: slice-glyphs <strip.png> <grow-page.png> <outdir>")
    exit(1)
}
let outDir = args[3]
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

// ── digits, from the strip ──────────────────────────────────────────────

guard let strip = loadRGBA(args[1]) else { print("cannot read strip"); exit(1) }
let SW = strip.w, SH = strip.h
var sbuf = strip.buf

@inline(__always) func stripInk(_ x: Int, _ y: Int) -> Double {
    let i = (y * SW + x) * 4
    return 255 - lum(Int(sbuf[i]), Int(sbuf[i + 1]), Int(sbuf[i + 2]))   // white paper -> 0
}

var bands: [(Int, Int)] = []
var runStart = -1
for y in 0..<SH {
    var ink = 0
    for x in 0..<SW where stripInk(x, y) > 24 { ink += 1; if ink > 2 { break } }
    let has = ink > 2
    if has && runStart < 0 { runStart = y }
    if !has && runStart >= 0 { bands.append((runStart, y - 1)); runStart = -1 }
}
if runStart >= 0 { bands.append((runStart, SH - 1)) }

let order = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]
guard bands.count == order.count else {
    print("expected \(order.count) bands, found \(bands.count)"); exit(1)
}

struct Box { var x0: Int; var y0: Int; var x1: Int; var y1: Int }
var boxes: [String: Box] = [:]
for (i, band) in bands.enumerated() {
    var b = Box(x0: SW, y0: SH, x1: -1, y1: -1)
    for y in band.0...band.1 {
        for x in 0..<SW where stripInk(x, y) > 24 {
            b.x0 = min(b.x0, x); b.x1 = max(b.x1, x)
            b.y0 = min(b.y0, y); b.y1 = max(b.y1, y)
        }
    }
    boxes[order[i]] = b
}

// Line pitch, from the three glyphs that are flat top and bottom (1, 4, 7)
// and therefore share an ascent. Their ink tops are exactly one pitch apart.
let flat = ["1": 0, "4": 3, "7": 6]
let pitches = [(boxes["4"]!.y0 - boxes["1"]!.y0) / 3,
               (boxes["7"]!.y0 - boxes["4"]!.y0) / 3,
               (boxes["7"]!.y0 - boxes["1"]!.y0) / 6]
guard Set(pitches).count == 1 else { print("line pitch not uniform: \(pitches)"); exit(1) }
let pitch = pitches[0]
print("line pitch: \(pitch)px — flat glyphs 1, 4, 7 confirm a uniform grid")

// "1" is flat-bottomed, so its ink height is its ascent. Every other glyph's
// ascent follows from where its ink top sits on that grid.
let baseAscent = Double(boxes["1"]!.y1 - boxes["1"]!.y0 + 1)

// The advance centre is pinned by the vertically symmetric digits, whose ink
// centre is their advance centre.
let symmetric = ["0", "6", "8", "9"]
let centreX = symmetric.map { Double(boxes[$0]!.x0 + boxes[$0]!.x1 + 1) / 2 }.reduce(0, +) / Double(symmetric.count)
print(String(format: "advance centre: %.1fpx (from %@)", centreX, symmetric.joined(separator: ", ")))

var metrics: [Metric] = []
for (i, g) in order.enumerated() {
    let b = boxes[g]!
    let gw = b.x1 - b.x0 + 1, gh = b.y1 - b.y0 + 1
    let ascentPx = baseAscent + Double(i * pitch) - Double(b.y0 - boxes["1"]!.y0)
    let inkCentre = Double(b.x0 + b.x1 + 1) / 2

    var out = [UInt8](repeating: 0, count: gw * gh * 4)
    for y in 0..<gh {
        for x in 0..<gw {
            let a = max(0, min(255, stripInk(b.x0 + x, b.y0 + y)))
            out[(y * gw + x) * 4 + 3] = UInt8(a)       // premultiplied black
        }
    }
    writePNG(&out, gw, gh, to: "\(outDir)/digit-\(g).png")

    metrics.append(Metric(glyph: g,
                          w: Double(gw) / STRIP_SCALE,
                          h: Double(gh) / STRIP_SCALE,
                          ascent: ascentPx / STRIP_SCALE,
                          offsetX: (inkCentre - centreX) / STRIP_SCALE))
    print(String(format: "  %@  w %.2f  h %.2f  ascent %.2f  offsetX %+.2f",
                 g, Double(gw) / STRIP_SCALE, Double(gh) / STRIP_SCALE,
                 ascentPx / STRIP_SCALE, (inkCentre - centreX) / STRIP_SCALE))
}

// ── colon, from the active-timer page ───────────────────────────────────

guard let page = loadRGBA(args[2]) else { print("cannot read page"); exit(1) }
let PW = page.w
var pbuf = page.buf

// Printed at page units x 269.33 y 176.67, 27.67 wide, down to y 262.33,
// over the flat page background. Measured, with a margin for the alpha ramp.
let cx0 = Int(267.0 * PAGE_SCALE), cx1 = Int(300.0 * PAGE_SCALE)
let cy0 = Int(174.0 * PAGE_SCALE), cy1 = Int(265.0 * PAGE_SCALE)
let lumPaper = lum(141, 223, 255)     // #8DDFFF page background
let lumInk   = lum(5, 0, 0)           // #050000 type

@inline(__always) func pageAlpha(_ x: Int, _ y: Int) -> Double {
    let i = (y * PW + x) * 4
    let l = lum(Int(pbuf[i]), Int(pbuf[i + 1]), Int(pbuf[i + 2]))
    return max(0, min(1, (lumPaper - l) / (lumPaper - lumInk))) * 255
}

var kx0 = cx1, ky0 = cy1, kx1 = -1, ky1 = -1
for y in cy0...cy1 {
    for x in cx0...cx1 where pageAlpha(x, y) > 24 {
        kx0 = min(kx0, x); kx1 = max(kx1, x)
        ky0 = min(ky0, y); ky1 = max(ky1, y)
    }
}
let colW = kx1 - kx0 + 1, colH = ky1 - ky0 + 1
var colOut = [UInt8](repeating: 0, count: colW * colH * 4)
for y in 0..<colH {
    for x in 0..<colW {
        colOut[(y * colW + x) * 4 + 3] = UInt8(max(0, min(255, pageAlpha(kx0 + x, ky0 + y))))
    }
}
writePNG(&colOut, colW, colH, to: "\(outDir)/digit-colon.png")

// The active timer is printed at the strip's own size, so page units convert
// straight to strip points. Its baseline is the flat ink bottom of its "1".
let growBaseline = 261.0
let colAscent = growBaseline - Double(ky0) / PAGE_SCALE
let colInkCentre = Double(kx0 + kx1 + 1) / 2 / PAGE_SCALE
let colAdvanceCentre = 282.85       // fitted from the printed "10:00" and "0:00"
metrics.append(Metric(glyph: ":",
                      w: Double(colW) / PAGE_SCALE,
                      h: Double(colH) / PAGE_SCALE,
                      ascent: colAscent,
                      offsetX: colInkCentre - colAdvanceCentre))
print(String(format: "  :  w %.2f  h %.2f  ascent %.2f  offsetX %+.2f",
             Double(colW) / PAGE_SCALE, Double(colH) / PAGE_SCALE,
             colAscent, colInkCentre - colAdvanceCentre))

let enc = JSONEncoder()
enc.outputFormatting = [.prettyPrinted, .sortedKeys]
try? enc.encode(metrics).write(to: URL(fileURLWithPath: "\(outDir)/metrics.json"))
print("\nwrote \(metrics.count) glyphs + metrics.json")
