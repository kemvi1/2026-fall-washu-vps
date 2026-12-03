import Foundation
import AppKit

// Finds the tight bounding boxes of everything drawn on top of the flat page
// background, then merges boxes that sit close enough together to be one control.
// Reported in 874x402 page units so the numbers map straight onto the design frame.

let args = CommandLine.arguments
guard args.count >= 2, let img = NSImage(contentsOfFile: args[1]),
      let rep = NSBitmapImageRep(data: img.tiffRepresentation!) else {
    print("cannot load"); exit(1)
}
let W = rep.pixelsWide, H = rep.pixelsHigh
let scale = Double(W) / 874.0
let mergeGap = args.count >= 3 ? Int(args[2])! : 26

// optional crop in page units: x y w h  -- limits analysis to that part of the page
var cropX0 = 0, cropY0 = 0, cropX1 = W - 1, cropY1 = H - 1
if args.count >= 7, let cx = Double(args[3]), let cy = Double(args[4]),
   let cw = Double(args[5]), let ch = Double(args[6]) {
    cropX0 = max(0, Int(cx * scale)); cropY0 = max(0, Int(cy * scale))
    cropX1 = min(W - 1, Int((cx + cw) * scale)); cropY1 = min(H - 1, Int((cy + ch) * scale))
    print("cropped to page units x \(cx) y \(cy) w \(cw) h \(ch)")
}

// raw RGBA for speed
var px = [UInt8](repeating: 0, count: W * H * 4)
guard let ctx = CGContext(data: &px, width: W, height: H, bitsPerComponent: 8,
                          bytesPerRow: W * 4, space: CGColorSpaceCreateDeviceRGB(),
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
      let cg = rep.cgImage else { print("ctx fail"); exit(1) }
ctx.draw(cg, in: CGRect(x: 0, y: 0, width: W, height: H))

@inline(__always) func rgb(_ i: Int) -> (Int, Int, Int) {
    (Int(px[i * 4]), Int(px[i * 4 + 1]), Int(px[i * 4 + 2]))
}

// background = most common colour inside the analysed area
var histogram: [Int: Int] = [:]
for y in stride(from: cropY0, through: cropY1, by: 2) {
    for x in stride(from: cropX0, through: cropX1, by: 2) {
        let (r, g, b) = rgb(y * W + x)
        histogram[(r / 8) << 16 | (g / 8) << 8 | (b / 8), default: 0] += 1
    }
}
let bgKey = histogram.max { $0.value < $1.value }!.key
let bgR = ((bgKey >> 16) & 0xFF) * 8, bgG = ((bgKey >> 8) & 0xFF) * 8, bgB = (bgKey & 0xFF) * 8
print("page background ~ rgb(\(bgR), \(bgG), \(bgB))  #\(String(format: "%02X%02X%02X", bgR, bgG, bgB))")

let tol = 20
var fg = [Bool](repeating: false, count: W * H)
for y in cropY0...cropY1 {
    for x in cropX0...cropX1 {
        let i = y * W + x
        let (r, g, b) = rgb(i)
        if abs(r - bgR) > tol || abs(g - bgG) > tol || abs(b - bgB) > tol { fg[i] = true }
    }
}

// connected components, iterative flood fill
struct Box { var x0: Int; var y0: Int; var x1: Int; var y1: Int; var n: Int }
var seen = [Bool](repeating: false, count: W * H)
var boxes: [Box] = []
var stack: [Int] = []
for start in 0..<(W * H) where fg[start] && !seen[start] {
    stack.removeAll(keepingCapacity: true)
    stack.append(start); seen[start] = true
    var b = Box(x0: W, y0: H, x1: 0, y1: 0, n: 0)
    while let i = stack.popLast() {
        let x = i % W, y = i / W
        b.x0 = min(b.x0, x); b.x1 = max(b.x1, x)
        b.y0 = min(b.y0, y); b.y1 = max(b.y1, y)
        b.n += 1
        for dy in -1...1 {
            for dx in -1...1 {
                let nx = x + dx, ny = y + dy
                if nx < 0 || ny < 0 || nx >= W || ny >= H { continue }
                let j = ny * W + nx
                if fg[j] && !seen[j] { seen[j] = true; stack.append(j) }
            }
        }
    }
    if b.n > 60 { boxes.append(b) }
}

// merge boxes that are within mergeGap of each other
func near(_ a: Box, _ b: Box) -> Bool {
    let dx = max(0, max(a.x0 - b.x1, b.x0 - a.x1))
    let dy = max(0, max(a.y0 - b.y1, b.y0 - a.y1))
    return dx <= mergeGap && dy <= mergeGap
}
var merged = true
while merged {
    merged = false
    outer: for i in 0..<boxes.count {
        for j in (i + 1)..<boxes.count where near(boxes[i], boxes[j]) {
            boxes[i] = Box(x0: min(boxes[i].x0, boxes[j].x0), y0: min(boxes[i].y0, boxes[j].y0),
                           x1: max(boxes[i].x1, boxes[j].x1), y1: max(boxes[i].y1, boxes[j].y1),
                           n: boxes[i].n + boxes[j].n)
            boxes.remove(at: j)
            merged = true
            break outer
        }
    }
}

boxes.sort { ($0.y0 / 120, $0.x0) < ($1.y0 / 120, $1.x0) }
print("\nregions in 874 x 402 page units (x, y, w, h), top-left origin:\n")
print("#      x         y         w         h         px area")
for (k, b) in boxes.enumerated() {
    let x = Double(b.x0) / scale, y = Double(b.y0) / scale
    let w = Double(b.x1 - b.x0 + 1) / scale, h = Double(b.y1 - b.y0 + 1) / scale
    print(String(format: "%-6d %-9.2f %-9.2f %-9.2f %-9.2f %d", k + 1, x, y, w, h, b.n))
}
