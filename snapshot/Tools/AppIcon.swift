// Draw at each native icon size so the small Finder variants retain crisp edges.
import Foundation
import CoreGraphics
import ImageIO

@main enum AppIcon {
    static let rgb = CGColorSpace(name: CGColorSpace.sRGB)!

    static func main() throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for points in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let suffix = scale == 2 ? "@2x" : ""
                let url = directory.appendingPathComponent("icon_\(points)x\(points)\(suffix).png")
                let output = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
                CGImageDestinationAddImage(output, draw(pixels: points * scale), nil)
                guard CGImageDestinationFinalize(output) else { throw CocoaError(.fileWriteUnknown) }
            }
        }
    }

    static func draw(pixels: Int) -> CGImage {
        let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                            bytesPerRow: 0, space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let factor = CGFloat(pixels) / 1024
        ctx.scaleBy(x: factor, y: factor)
        func tile(_ rect: CGRect, radius: CGFloat) -> CGPath {
            CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
        func fill(_ path: CGPath, from: CGPoint, to: CGPoint, colors: [CGFloat]) {
            ctx.saveGState()
            ctx.addPath(path)
            ctx.clip()
            let gradient = CGGradient(colorSpace: rgb, colorComponents: colors, locations: nil,
                                      count: colors.count / 4)!
            ctx.drawLinearGradient(gradient, start: from, end: to,
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            ctx.restoreGState()
        }
        let base = tile(CGRect(x: 100, y: 100, width: 824, height: 824), radius: 186)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 27 * factor,
                      color: CGColor(gray: 0, alpha: 0.23))
        ctx.addPath(base)
        ctx.fillPath()
        ctx.restoreGState()
        fill(base, from: CGPoint(x: 238, y: 924), to: CGPoint(x: 774, y: 100),
             colors: [0.15, 0.69, 1, 1, 0.02, 0.38, 0.96, 1, 0.08, 0.17, 0.67, 1])
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.97))
        ctx.setLineCap(.round)
        ctx.setLineWidth(pixels <= 32 ? 62 : 48)
        for x in [-1.0, 1.0] {
            for y in [-1.0, 1.0] {
                ctx.saveGState()
                ctx.translateBy(x: 512, y: 512)
                ctx.scaleBy(x: CGFloat(x), y: CGFloat(y))
                ctx.move(to: CGPoint(x: 118, y: 214))
                ctx.addArc(tangent1End: CGPoint(x: 260, y: 214),
                           tangent2End: CGPoint(x: 260, y: 76), radius: 72)
                ctx.addLine(to: CGPoint(x: 260, y: 76))
                ctx.strokePath()
                ctx.restoreGState()
            }
        }
        let light = tile(CGRect(x: 344, y: 390, width: 336, height: 244), radius: 43)
        fill(light, from: CGPoint(x: 421, y: 621), to: CGPoint(x: 604, y: 380),
             colors: [1, 1, 1, 1, 0.63, 0.96, 1, 1, 0.32, 0.83, 1, 1])
        return ctx.makeImage()!
    }
}
