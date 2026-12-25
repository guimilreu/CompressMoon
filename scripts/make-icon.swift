// Draws the app icon: a moon of dots, bright where the light falls and small in the shadow.
// Usage: swift scripts/make-icon.swift Resources/AppIcon.icns [docs/icon.png]
import AppKit

func draw(_ pixels: Int) -> Data {
    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let k = CGFloat(pixels) / 1024
    context.scaleBy(x: k, y: k)
    func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }
    let shape = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -12 * k), blur: 28 * k, color: color(0, 0.32))
    context.addPath(shape)
    context.setFillColor(color(0x15181F))
    context.fillPath()
    context.restoreGState()
    context.addPath(shape)
    context.clip()
    let gradient = CGGradient(colorsSpace: nil, colors: [color(0x353E4C), color(0x15181F)] as CFArray, locations: nil)!
    context.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])

    // Small sizes get fewer and bigger dots.
    let count = pixels <= 32 ? 5 : pixels <= 64 ? 7 : 9, step = 616 / CGFloat(count), middle = CGFloat(count - 1) / 2
    let ramp: [UInt32] = [0x5B8CFF, 0x9B74FF, 0xCB3D78, 0xF5533D, 0xFF841C, 0xFFD054, 0xFFF6D2]
    let craters: [(x: CGFloat, y: CGFloat, size: CGFloat)] = count == 9 ? [(-0.23, 0.23, 0.2), (0.46, -0.1, 0.18)] : []
    for row in 0..<count {
        for column in 0..<count {
            let x = (CGFloat(column) - middle) / (middle + 0.35), y = (CGFloat(row) - middle) / (middle + 0.35), away = hypot(x, y)
            guard away <= 1 else { continue }
            let light = max(0, x * 0.5 + y * 0.5 + max(0, 1 - away * away).squareRoot() * 0.72)
            let isCrater = craters.contains { hypot(x - $0.x, y - $0.y) < $0.size }
            let heat = min(0.999, max(0.05, 0.06 + light * 0.96 - (isCrater ? 0.2 : 0)))
            let radius = step * (0.2 + 0.25 * heat)
            context.setFillColor(color(ramp[Int(heat * CGFloat(ramp.count))]))
            context.fillEllipse(in: CGRect(x: 512 + (CGFloat(column) - middle) * step - radius, y: 512 + (CGFloat(row) - middle) * step - radius, width: radius * 2, height: radius * 2))
        }
    }
    return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
}

let output = URL(fileURLWithPath: CommandLine.arguments[1])
if CommandLine.arguments.count > 2 { try draw(256).write(to: URL(fileURLWithPath: CommandLine.arguments[2])) }
let set = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: set.appending(path: "icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: set.appending(path: "icon_\(size)x\(size)@2x.png"))
}
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", set.path, "-o", output.path]
try tool.run()
tool.waitUntilExit()
try FileManager.default.removeItem(at: set)
exit(tool.terminationStatus)
