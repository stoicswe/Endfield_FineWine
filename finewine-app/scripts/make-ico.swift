// Makes a Windows .ico of FineWine's icon from the icon exports, for the runtime: Wine's own
// logo (user32's IDI_WINLOGO, the wine glass) and winecfg's icon are replaced by it, so that
// Wine's own windows, dialogs and Dock icons show FineWine (scripts/build-finewine-runtime.sh,
// after the patches are applied).
//
// Usage: swift make-ico.swift <Icon Exports folder> <variant> <out.ico>
//   variant is the appearance in the export names, as for make-icns.swift (Dark is the app's).
//
// The icon is drawn on the Mac's icon grid (a rounded square 824/1024 of the size, centred), as
// a Mac app icon is, since it is shown by macOS. Sizes up to 64 are 32-bit DIBs, which every
// reader of icons takes; 128 and 256 are PNG, as Windows Vista and later store them.

import AppKit

let args = CommandLine.arguments
guard args.count == 4 else {
    FileHandle.standardError.write(Data("usage: make-ico.swift <exports> <variant> <out.ico>\n".utf8))
    exit(2)
}
let exports = URL(fileURLWithPath: args[1])
let variant = args[2]
let output = URL(fileURLWithPath: args[3])

guard let source = NSImage(contentsOf: exports.appendingPathComponent("Icon-iOS-\(variant)-1024@1x.png")) else {
    FileHandle.standardError.write(Data("missing export: Icon-iOS-\(variant)-1024@1x.png\n".utf8))
    exit(1)
}

func render(_ pixels: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: pixels * 4, bitsPerPixel: 32)!
    rep.size = NSSize(width: pixels, height: pixels)
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    context.imageInterpolation = .high
    NSGraphicsContext.current = context
    // Small icons use more of their square, or the picture is lost in the margin.
    let fraction: CGFloat = pixels <= 16 ? 15.0 / 16 : (pixels <= 32 ? 0.9 : 824.0 / 1024)
    let side = CGFloat(pixels) * fraction
    let inset = (CGFloat(pixels) - side) / 2
    let rect = NSRect(x: inset, y: inset, width: side, height: side)
    NSBezierPath(roundedRect: rect, xRadius: side * 0.225, yRadius: side * 0.225).addClip()
    source.draw(in: rect, from: .zero, operation: .copy, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func le16(_ v: Int) -> Data { Data([UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF)]) }
func le32(_ v: Int) -> Data { Data([UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 24 & 0xFF)]) }

/// A 32-bit DIB as an icon stores it: BITMAPINFOHEADER with twice the height, rows from the
/// bottom, BGRA not premultiplied, then the AND mask (all 0: the alpha decides).
func dib(_ rep: NSBitmapImageRep) -> Data {
    let n = rep.pixelsWide
    var d = Data()
    for field in [le32(40), le32(n), le32(n * 2), le16(1), le16(32)] { d += field }
    for _ in 0..<6 { d += le32(0) }   // compression, image size, resolution, colours
    let bytes = rep.bitmapData!
    let stride = rep.bytesPerRow
    for y in (0..<n).reversed() {
        for x in 0..<n {
            let p = bytes + y * stride + x * 4
            var r = Int(p[0]), g = Int(p[1]), b = Int(p[2])
            let a = Int(p[3])
            if a > 0 && a < 255 {   // NSBitmapImageRep's pixels are premultiplied
                r = min(255, r * 255 / a); g = min(255, g * 255 / a); b = min(255, b * 255 / a)
            }
            d += Data([UInt8(b), UInt8(g), UInt8(r), UInt8(a)])
        }
    }
    let maskStride = ((n + 31) / 32) * 4
    d += Data(count: maskStride * n)
    return d
}

let sizes = [16, 24, 32, 48, 64, 128, 256]
var images: [Data] = []
for size in sizes {
    let rep = render(size)
    images.append(size <= 64 ? dib(rep) : rep.representation(using: .png, properties: [:])!)
}

var ico = Data()
for field in [le16(0), le16(1), le16(sizes.count)] { ico += field }
var offset = 6 + 16 * sizes.count
for (size, image) in zip(sizes, images) {
    ico += Data([UInt8(size == 256 ? 0 : size), UInt8(size == 256 ? 0 : size), 0, 0])
    for field in [le16(1), le16(32), le32(image.count), le32(offset)] { ico += field }
    offset += image.count
}
for image in images { ico += image }
try ico.write(to: output)
