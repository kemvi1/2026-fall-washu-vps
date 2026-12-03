import Foundation
import AppKit

// Reports where a given colour appears on the page: the overall bounding box plus
// the separate horizontal spans it occupies. Used to locate controls that sit flush
// against each other, where connected-component analysis merges them into one blob.

let args = CommandLine.arguments
guard args.count >= 3 else {
    print("usage: colour-spans <png> <#RRGGBB|sample:x,y> [tolerance]")
    exit(1)
}
guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil),
      let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { print("no image"); exit(1) }
let W = cg.width, H = cg.height
let scale = Double(W) / 874.0
var buf = [UInt8](repeating: 0, count: W * H * 4)
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: &buf, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                    space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.draw(cg, in: CGRect(x: 0, y: 0, width: W, height: H))

var target = (r: 0, g: 0, b: 0)
if args[2].hasPrefix("sample:") {
    let parts = args[2].dropFirst(7).split(separator: ",").map { Int(Double($0)! * scale) }
    let i = (parts[1] * W + parts[0]) * 4
    target = (Int(buf[i]), Int(buf[i + 1]), Int(buf[i + 2]))
    print("sampled at page (\(args[2].dropFirst(7))) -> #\(String(format: "%02X%02X%02X", target.r, target.g, target.b))")
} else {
    let hex = args[2].replacingOccurrences(of: "#", with: "")
    let v = Int(hex, radix: 16)!
    target = ((v >> 16) & 255, (v >> 8) & 255, v & 255)
}
let tol = args.count >= 4 ? Int(args[3])! : 10

var cols = [Int](repeating: 0, count: W)
var rows = [Int](repeating: 0, count: H)
var x0 = W, y0 = H, x1 = -1, y1 = -1
for y in 0..<H {
    for x in 0..<W {
        let i = (y * W + x) * 4
        if abs(Int(buf[i]) - target.r) <= tol && abs(Int(buf[i + 1]) - target.g) <= tol
            && abs(Int(buf[i + 2]) - target.b) <= tol && buf[i + 3] > 128 {
            cols[x] += 1; rows[y] += 1
            if x < x0 { x0 = x }; if x > x1 { x1 = x }
            if y < y0 { y0 = y }; if y > y1 { y1 = y }
        }
    }
}
if x1 < 0 { print("colour not found"); exit(0) }
print(String(format: "overall  x %.2f  y %.2f  w %.2f  h %.2f",
             Double(x0) / scale, Double(y0) / scale,
             Double(x1 - x0 + 1) / scale, Double(y1 - y0 + 1) / scale))

func spans(_ counts: [Int], _ minRun: Int, _ label: String, _ limit: Int) {
    var out: [(Int, Int)] = []
    var start = -1
    for i in 0..<counts.count {
        let on = counts[i] >= minRun
        if on && start < 0 { start = i }
        if !on && start >= 0 { out.append((start, i - 1)); start = -1 }
    }
    if start >= 0 { out.append((start, counts.count - 1)) }
    let kept = out.filter { Double($1 - $0 + 1) / scale >= 3 }
    print("\(label) spans (page units):")
    for (a, b) in kept.prefix(limit) {
        print(String(format: "   %.2f ... %.2f   (%.2f)", Double(a) / scale, Double(b) / scale, Double(b - a + 1) / scale))
    }
}
spans(cols, max(8, (y1 - y0) / 12), "columns", 12)
spans(rows, max(8, (x1 - x0) / 12), "rows", 12)
