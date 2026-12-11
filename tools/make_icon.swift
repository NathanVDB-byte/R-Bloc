// Génère AppIcon.icns à partir du logo. À relancer seulement si le logo change :
//   swift tools/make_icon.swift logo_R.jpg AppIcon.icns
import AppKit

let args = CommandLine.arguments
guard args.count == 3, let source = NSImage(contentsOfFile: args[1])?
    .cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fatalError("usage : make_icon.swift <logo.jpg> <sortie.icns>")
}

let canvas = 1024
let plate = CGRect(x: 100, y: 100, width: 824, height: 824) // Grille des icônes macOS
let cornerRadius: CGFloat = 185
// Boîte englobante du « R. » dans le logo, mesurée depuis le coin haut gauche.
let glyph = CGRect(x: 245, y: 228, width: 637, height: 537)
let scale: CGFloat = 0.80

/// Le JPG a un fond presque blanc et bruité : on le rend blanc pur, sans toucher au logo.
func cleanedLogo(_ image: CGImage) -> CGImage {
    let width = image.width, height = image.height
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    let pixels = context.data!.bindMemory(to: UInt8.self, capacity: width * height * 4)
    for i in stride(from: 0, to: width * height * 4, by: 4) {
        let darkest = Double(min(pixels[i], pixels[i + 1], pixels[i + 2]))
        let t = min(max(0, (darkest - 225) / 20), 1)
        guard t > 0 else { continue }
        for c in 0..<3 { pixels[i + c] = UInt8(Double(pixels[i + c]) * (1 - t) + 255 * t) }
    }
    return context.makeImage()!
}

let context = CGContext(data: nil, width: canvas, height: canvas, bitsPerComponent: 8, bytesPerRow: canvas * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
context.interpolationQuality = .high
let path = CGPath(roundedRect: plate, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

// Plaque blanche avec ombre portée, pour qu'elle se détache aussi sur un fond clair.
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: CGColor(gray: 0, alpha: 0.30))
context.setFillColor(.white)
context.addPath(path)
context.fillPath()
context.restoreGState()

// Logo : le « R. » est centré dans la plaque, l'image source étant décalée vers la droite.
context.saveGState()
context.addPath(path)
context.clip()
let size = CGFloat(source.width) * scale
let originX = CGFloat(canvas) / 2 - glyph.midX * scale
let originY = CGFloat(canvas) / 2 - (CGFloat(source.height) - glyph.midY) * scale
context.draw(cleanedLogo(source), in: CGRect(x: originX, y: originY, width: size, height: size))
context.restoreGState()

let master = NSBitmapImageRep(cgImage: context.makeImage()!)

// Toutes les tailles attendues par macOS, puis assemblage avec iconutil.
let fm = FileManager.default
let iconset = fm.temporaryDirectory.appendingPathComponent("AppIcon-\(UUID().uuidString).iconset")
try! fm.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: iconset) }

func writePNG(pixels: Int, name: String) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    master.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: iconset.appendingPathComponent(name))
}

for points in [16, 32, 128, 256, 512] {
    writePNG(pixels: points, name: "icon_\(points)x\(points).png")
    writePNG(pixels: points * 2, name: "icon_\(points)x\(points)@2x.png")
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", args[2]]
try! iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else { fatalError("iconutil a échoué") }
print("OK : \(args[2])")
