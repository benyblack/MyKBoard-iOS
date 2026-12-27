// Draws the app icon: swift tools/icon.swift App/Assets.xcassets/AppIcon.appiconset/icon.png
import AppKit

let size = 1024
let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}
let gradient = CGGradient(colorsSpace: nil, colors: [color(0x1F2A6B), color(0x3D6BFF)] as CFArray, locations: nil)!
context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 1024, y: 1024), options: [])
context.setFillColor(color(0xFFFFFF, 0.2))
for (row, keys) in [4, 3, 4].enumerated() {
    for i in 0..<keys {
        let x = 512 - CGFloat(keys) * 100 + CGFloat(i) * 200 + 14, y = 226 + CGFloat(row) * 200 + 14
        context.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: 172, height: 172), cornerWidth: 44, cornerHeight: 44, transform: nil))
    }
}
context.fillPath()
context.setStrokeColor(color(0xFFFFFF))
context.setLineWidth(64)
context.setLineCap(.round)
context.move(to: CGPoint(x: 212, y: 712))
context.addCurve(to: CGPoint(x: 512, y: 470), control1: CGPoint(x: 330, y: 380), control2: CGPoint(x: 430, y: 330))
context.addCurve(to: CGPoint(x: 812, y: 330), control1: CGPoint(x: 600, y: 620), control2: CGPoint(x: 740, y: 640))
context.strokePath()
context.setFillColor(color(0xFFFFFF))
context.fillEllipse(in: CGRect(x: 732, y: 250, width: 160, height: 160))
let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
try! png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
