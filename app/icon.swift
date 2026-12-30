// Dessine l'icône de l'app (1024 × 1024) : un disque et ses copies. Usage : icon <fichier.png>
import AppKit

let side = 1024
let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                             hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
func color(_ hex: Int) -> NSColor {
    NSColor(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}
// Fond arrondi, aux marges des icônes de macOS
let ground = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
NSGradient(starting: color(0x0a6b52), ending: color(0x36c79a))!.draw(in: ground, angle: 90)
ground.addClip()
// Deux copies datées, en retrait derrière le disque
for (index, alpha) in [0.3, 0.55].enumerated() {
    color(0xffffff).withAlphaComponent(alpha).setFill()
    let inset = CGFloat(130 - index * 55)
    NSBezierPath(roundedRect: NSRect(x: 215 + inset, y: 640 - CGFloat(index) * 75, width: 594 - inset * 2, height: 130), xRadius: 40, yRadius: 40).fill()
}
// Disque externe
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
shadow.shadowBlurRadius = 40
shadow.shadowOffset = NSSize(width: 0, height: -22)
NSGraphicsContext.saveGraphicsState()
shadow.set()
color(0xffffff).setFill()
let disk = NSBezierPath(roundedRect: NSRect(x: 215, y: 260, width: 594, height: 300), xRadius: 62, yRadius: 62)
disk.fill()
NSGraphicsContext.restoreGraphicsState()
color(0xd9e4f2).setFill()
NSBezierPath(roundedRect: NSRect(x: 285, y: 345, width: 300, height: 36), xRadius: 18, yRadius: 18).fill()
color(0x34c759).setFill()
NSBezierPath(ovalIn: NSRect(x: 672, y: 330, width: 66, height: 66)).fill()
try! image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
