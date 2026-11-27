import AppKit

// Usage: swift scripts/make-icon.swift [input.png] [output.png]
let args = CommandLine.arguments
let input = args.count > 1 ? args[1] : "assets/metanoia-icono.png"
let output = args.count > 2 ? args[2] : "assets/icon-1024.png"

guard let src = NSImage(contentsOfFile: input) else { fatalError("Cannot read \(input)") }
let size = 1024
guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { fatalError() }
NSGraphicsContext.saveGraphicsState()
let ctx = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = ctx
let margin: CGFloat = 100                       // ~10% transparent margin
let body = CGRect(x: margin, y: margin, width: 1024 - 2 * margin, height: 1024 - 2 * margin)
let path = NSBezierPath(roundedRect: body, xRadius: body.width * 0.2237, yRadius: body.width * 0.2237)
NSColor(srgbRed: 0x10/255, green: 0x10/255, blue: 0x10/255, alpha: 1).setFill()
path.fill()
path.addClip()
// The source has a lot of black padding: crop to its central glyph (~575px square) so the icon reads well.
let crop = NSRect(x: 627 - 300, y: 1254 - 627 - 300, width: 600, height: 600)
let iconSide = body.width * 0.78
let r = CGRect(x: body.midX - iconSide / 2, y: body.midY - iconSide / 2, width: iconSide, height: iconSide)
// plusLighter: the source's pure-black background adds nothing, so #101010 shows through.
src.draw(in: r, from: crop, operation: .plusLighter, fraction: 1)
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
print("Wrote \(output)")
