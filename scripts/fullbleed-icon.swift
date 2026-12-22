// Makes a full-bleed square app icon from artwork that carries its own
// rounded tile and transparent margin. macOS 26 shows such artwork shrunken
// inside a grey frame; a full-bleed square is masked to the system shape
// instead. The artwork is scaled about its centre until its own rounded
// rim falls outside the system mask, over a fill sampled from the tile.
//
//   swift scripts/fullbleed-icon.swift IN.png OUT.png [scale]
import AppKit

let args = CommandLine.arguments
guard args.count >= 3, let src = NSImage(contentsOfFile: args[1]),
      let rep = NSBitmapImageRep(data: src.tiffRepresentation!) else {
    FileHandle.standardError.write("usage: fullbleed-icon IN.png OUT.png [scale]\n".data(using: .utf8)!)
    exit(1)
}
let scale = args.count > 3 ? CGFloat(Double(args[3]) ?? 1.2) : 1.2
let size = 1024
let w = CGFloat(rep.pixelsWide), h = CGFloat(rep.pixelsHigh)
// The tile's ground just inside its left edge, halfway down.
let fill = rep.colorAt(x: Int(w * 0.09), y: Int(h * 0.5)) ?? NSColor(srgbRed: 0.35, green: 0.02, blue: 0.06, alpha: 1)

let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)
NSGraphicsContext.current?.imageInterpolation = .high
fill.withAlphaComponent(1).setFill()
NSRect(x: 0, y: 0, width: size, height: size).fill()
let side = CGFloat(size) * scale
let r = NSRect(x: (CGFloat(size) - side) / 2, y: (CGFloat(size) - side) / 2, width: side, height: side)
src.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1)
NSGraphicsContext.restoreGraphicsState()
try! out.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
