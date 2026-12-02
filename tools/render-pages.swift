import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// Renders a PDF page straight into an sRGB bitmap so the exported colours match
// the document's own values. PDFKit's thumbnail path colour-manages the output,
// which shifted the page background away from its authored value.

let args = CommandLine.arguments
guard args.count >= 4 else {
    FileHandle.standardError.write("usage: render-pages <pdf> <outdir> <scale> [outname]\n".data(using: .utf8)!)
    exit(1)
}
let pdfPath = args[1]
let outDir = args[2]
let scale = CGFloat(Double(args[3]) ?? 3.0)
let explicitName = args.count >= 5 ? args[4] : nil

guard let doc = CGPDFDocument(URL(fileURLWithPath: pdfPath) as CFURL) else {
    FileHandle.standardError.write("cannot open \(pdfPath)\n".data(using: .utf8)!)
    exit(1)
}
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
let base = explicitName ?? URL(fileURLWithPath: pdfPath).deletingPathExtension().lastPathComponent

for i in 1...doc.numberOfPages {
    guard let page = doc.page(at: i) else { continue }
    let box = page.getBoxRect(.mediaBox)
    let rot = page.rotationAngle
    var pw = box.width, ph = box.height
    if rot == 90 || rot == 270 { swap(&pw, &ph) }
    let w = Int((pw * scale).rounded()), h = Int((ph * scale).rounded())

    guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                              bytesPerRow: 0, space: cs,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
    ctx.interpolationQuality = .high
    // getDrawingTransform only ever scales down to fit, so apply the scale directly.
    ctx.scaleBy(x: scale, y: scale)
    if rot != 0 {
        ctx.translateBy(x: pw / 2, y: ph / 2)
        ctx.rotate(by: -CGFloat(rot) * .pi / 180)
        ctx.translateBy(x: -box.width / 2, y: -box.height / 2)
    }
    ctx.translateBy(x: -box.origin.x, y: -box.origin.y)
    ctx.drawPDFPage(page)

    guard let cg = ctx.makeImage() else { continue }
    let name = doc.numberOfPages == 1 ? "\(base).png" : "\(base)-p\(i).png"
    let url = URL(fileURLWithPath: outDir).appendingPathComponent(name) as CFURL
    guard let out = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil) else { continue }
    CGImageDestinationAddImage(out, cg, nil)
    CGImageDestinationFinalize(out)
    print("\(name) | \(w)x\(h) | page \(Int(box.width))x\(Int(box.height)) | rotation \(rot)")
}
