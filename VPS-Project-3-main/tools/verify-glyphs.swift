import Foundation
import AppKit
import UniformTypeIdentifiers

// Sets a countdown string with the sliced glyphs, composites it over the page
// background, and pixel-diffs it against the printed string on the real design
// page. With --fit it coordinate-descends the layout parameters first, so the
// numbers that end up in the app are measured against the artwork rather than
// assumed.

let PAGE_SCALE = 3.0

struct Metric: Codable { let glyph: String; let w: Double; let h: Double; let ascent: Double; let offsetX: Double }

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

let a = CommandLine.arguments
guard a.count >= 10 else {
    print("usage: verify-glyphs <page.png> <glyphsDir> <string> <x0> <baseline> <scale> <A> <Ac> <regionX,Y,W,H> [--fit]")
    exit(1)
}
let pagePath = a[1], glyphDir = a[2], text = a[3]
var x0 = Double(a[4])!, baseline = Double(a[5])!, scale = Double(a[6])!
var A = Double(a[7])!, Ac = Double(a[8])!
let reg = a[9].split(separator: ",").map { Double($0)! }
let doFit = a.contains("--fit")

guard let page = loadRGBA(pagePath) else { print("no page"); exit(1) }
let PW = page.w, PH = page.h
let pbuf = page.buf

let mData = try! Data(contentsOf: URL(fileURLWithPath: "\(glyphDir)/metrics.json"))
var M: [String: Metric] = [:]
for m in try! JSONDecoder().decode([Metric].self, from: mData) { M[m.glyph] = m }

// glyph bitmaps, kept at native resolution and sampled when drawn
var G: [String: (buf: [UInt8], w: Int, h: Int)] = [:]
for g in M.keys {
    let name = g == ":" ? "digit-colon.png" : "digit-\(g).png"
    G[g] = loadRGBA("\(glyphDir)/\(name)")!
}

let rx0 = Int(reg[0] * PAGE_SCALE), ry0 = Int(reg[1] * PAGE_SCALE)
let rx1 = min(PW - 1, Int((reg[0] + reg[2]) * PAGE_SCALE)), ry1 = min(PH - 1, Int((reg[1] + reg[3]) * PAGE_SCALE))

// background colour, sampled from a corner of the region
let bgI = (ry0 * PW + rx0) * 4
let bgR = Double(pbuf[bgI]), bgG = Double(pbuf[bgI + 1]), bgB = Double(pbuf[bgI + 2])

func advance(_ ch: Character) -> Double { ch == ":" ? Ac : A }

// Returns the composed coverage for the region: alpha per pixel.
func compose(_ x0: Double, _ baseline: Double, _ scale: Double, _ A: Double, _ Ac: Double) -> [Double] {
    let rw = rx1 - rx0 + 1, rh = ry1 - ry0 + 1
    var cov = [Double](repeating: 0, count: rw * rh)
    let chars = Array(text)
    guard let first = chars.first else { return cov }
    var centre = x0 + advance(first) * scale / 2
    for (i, ch) in chars.enumerated() {
        let key = String(ch)
        guard let m = M[key], let g = G[key] else { continue }
        let inkCentre = centre + m.offsetX * scale
        let left = inkCentre - m.w * scale / 2
        let top = baseline - m.ascent * scale
        let dw = m.w * scale * PAGE_SCALE, dh = m.h * scale * PAGE_SCALE
        let dx = left * PAGE_SCALE, dy = top * PAGE_SCALE
        var py = Int(dy.rounded(.down))
        while Double(py) < dy + dh {
            var px = Int(dx.rounded(.down))
            while Double(px) < dx + dw {
                if px >= rx0 && px <= rx1 && py >= ry0 && py <= ry1 {
                    // bilinear sample of the glyph's alpha
                    let u = (Double(px) + 0.5 - dx) / dw * Double(g.w) - 0.5
                    let v = (Double(py) + 0.5 - dy) / dh * Double(g.h) - 0.5
                    let u0 = Int(u.rounded(.down)), v0 = Int(v.rounded(.down))
                    let fu = u - Double(u0), fv = v - Double(v0)
                    var acc = 0.0
                    for (ox, wx) in [(0, 1 - fu), (1, fu)] {
                        for (oy, wy) in [(0, 1 - fv), (1, fv)] {
                            let sx = min(max(u0 + ox, 0), g.w - 1), sy = min(max(v0 + oy, 0), g.h - 1)
                            acc += Double(g.buf[(sy * g.w + sx) * 4 + 3]) * wx * wy
                        }
                    }
                    let idx = (py - ry0) * rw + (px - rx0)
                    cov[idx] = min(255, cov[idx] + acc)
                }
                px += 1
            }
            py += 1
        }
        if i + 1 < chars.count {
            centre += (advance(ch) + advance(chars[i + 1])) / 2 * scale
        }
    }
    return cov
}

// Printed coverage, recovered from the page the same way the slicer does.
func printedCoverage() -> [Double] {
    let rw = rx1 - rx0 + 1, rh = ry1 - ry0 + 1
    var cov = [Double](repeating: 0, count: rw * rh)
    let lb = (bgR * 299 + bgG * 587 + bgB * 114) / 1000
    let li = (5.0 * 299) / 1000
    for y in ry0...ry1 {
        for x in rx0...rx1 {
            let i = (y * PW + x) * 4
            let l = (Double(pbuf[i]) * 299 + Double(pbuf[i + 1]) * 587 + Double(pbuf[i + 2]) * 114) / 1000
            cov[(y - ry0) * rw + (x - rx0)] = max(0, min(1, (lb - l) / (lb - li))) * 255
        }
    }
    return cov
}

let printed = printedCoverage()
func score(_ x0: Double, _ b: Double, _ s: Double, _ A: Double, _ Ac: Double) -> Double {
    let c = compose(x0, b, s, A, Ac)
    var sum = 0.0
    for i in 0..<c.count { let d = c[i] - printed[i]; sum += d * d }
    return (sum / Double(c.count)).squareRoot()
}

if doFit {
    var best = score(x0, baseline, scale, A, Ac)
    print(String(format: "start   rms %.3f   x0 %.3f  baseline %.3f  scale %.5f  A %.3f  Ac %.3f", best, x0, baseline, scale, A, Ac))
    var steps = [("x0", 1.0), ("baseline", 1.0), ("scale", 0.01), ("A", 0.5), ("Ac", 0.5)]
    for pass in 0..<6 {
        for (i, (name, step)) in steps.enumerated() {
            var improved = true
            while improved {
                improved = false
                for dir in [-1.0, 1.0] {
                    var t = (x0, baseline, scale, A, Ac)
                    switch name {
                    case "x0": t.0 += dir * step
                    case "baseline": t.1 += dir * step
                    case "scale": t.2 += dir * step
                    case "A": t.3 += dir * step
                    default: t.4 += dir * step
                    }
                    let sc = score(t.0, t.1, t.2, t.3, t.4)
                    if sc < best - 1e-6 {
                        best = sc; (x0, baseline, scale, A, Ac) = t; improved = true
                    }
                }
            }
            steps[i].1 = step / 2
        }
        print(String(format: "pass %d  rms %.3f   x0 %.3f  baseline %.3f  scale %.5f  A %.3f  Ac %.3f", pass + 1, best, x0, baseline, scale, A, Ac))
    }
}

let finalCov = compose(x0, baseline, scale, A, Ac)
var sum = 0.0, maxd = 0.0, over = 0
for i in 0..<finalCov.count {
    let d = abs(finalCov[i] - printed[i])
    sum += d * d; maxd = max(maxd, d); if d > 48 { over += 1 }
}
let rms = (sum / Double(finalCov.count)).squareRoot()
print(String(format: "\nFINAL  x0 %.3f  baseline %.3f  scale %.5f  A %.3f  Ac %.3f", x0, baseline, scale, A, Ac))
print(String(format: "rms coverage error %.3f/255   max %.0f   pixels off by >48: %d of %d (%.3f%%)",
             rms, maxd, over, finalCov.count, Double(over) / Double(finalCov.count) * 100))

// side-by-side: printed | composed | difference
let rw = rx1 - rx0 + 1, rh = ry1 - ry0 + 1
var out = [UInt8](repeating: 255, count: rw * 3 * rh * 4)
for y in 0..<rh {
    for x in 0..<rw {
        let p = printed[y * rw + x] / 255, c = finalCov[y * rw + x] / 255
        let d = abs(p - c)
        func put(_ col: Int, _ r: Double, _ g: Double, _ b: Double) {
            let o = (y * rw * 3 + col) * 4
            out[o] = UInt8(r); out[o + 1] = UInt8(g); out[o + 2] = UInt8(b); out[o + 3] = 255
        }
        put(x,          bgR * (1 - p), bgG * (1 - p), bgB * (1 - p))
        put(rw + x,     bgR * (1 - c), bgG * (1 - c), bgB * (1 - c))
        put(rw * 2 + x, 255, 255 * (1 - d), 255 * (1 - d))   // red where they disagree
    }
}
let ctx = CGContext(data: &out, width: rw * 3, height: rh, bitsPerComponent: 8, bytesPerRow: rw * 3 * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
if let img = ctx.makeImage() {
    let path = "\(glyphDir)/../../shots/compare-\(URL(fileURLWithPath: pagePath).deletingPathExtension().lastPathComponent).png"
    try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    if let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil) {
        CGImageDestinationAddImage(dest, img, nil)
        CGImageDestinationFinalize(dest)
        print("comparison written to \(path)")
    }
}
