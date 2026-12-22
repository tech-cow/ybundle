// Standalone test with generated pixel rows. No actual screen capture.
import AppKit
import CaptureKit

@main struct LongShotTests {
    static func main() async throws {
        let width = 440, rows = 2600, head = 56, foot = 46, middle = 520
        var rng: UInt64 = 1785
        func rand(_ n: Int) -> Int {
            rng = rng &* 6364136223846793005 &+ 1
            return Int(rng >> 33) % n
        }
        let stride = width * 4
        let viewport = head + middle + foot
        var page = [UInt8](repeating: 255, count: stride * rows)
        for _ in 0..<1500 {
            let left = rand(width - 20), top = rand(rows - 25)
            let color = UInt8(rand(255)), length = rand(84) + 6
            for y in top..<(top + 3 + rand(19)) {
                for x in left..<min(left + length, width - 10) {
                    let p = y * stride + x * 4
                    page[p] = color
                    page[p+1] = color
                    page[p+2] = color
                }
            }
        }
        func frame(_ pos: Int, height: Int = 520) -> CGImage {
            let body = page[(pos * stride)..<((pos + height) * stride)]
            var pixels = [UInt8](repeating: 91, count: stride * head)
            pixels.append(contentsOf: body)
            pixels.append(contentsOf: [UInt8](repeating: 22, count: stride * foot))
            let data = CGDataProvider(data: Data(pixels) as CFData)!
            return CGImage(width: width, height: height + head + foot, bitsPerComponent: 8,
                bitsPerPixel: 32, bytesPerRow: stride, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                provider: data, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        }
        func rgb(_ image: CGImage) -> [UInt8] {
            let ctx = CGContext(data: nil, width: width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: stride, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: image.height))
            // noneSkipLast may preserve arbitrary padding in byte 4. Compare only RGB.
            let bytes = ctx.data!.assumingMemoryBound(to: UInt8.self)
            var channels = [UInt8]()
            channels.reserveCapacity(width * image.height * 3)
            for i in Swift.stride(from: 0, to: image.height * stride, by: 4) {
                channels.append(bytes[i])
                channels.append(bytes[i + 1])
                channels.append(bytes[i + 2])
            }
            return channels
        }
        let assembler = LongShotAssembler()
        var heights: [Int] = []
        for offset in [0, 0, 86, 86, 212, 160, 212, 376, 488, 650, 650, 840, 920, 1560] {
            let progress = try await assembler.append(frame(offset))
            if let (_, height) = progress { heights.append(height - viewport) }
        }
        let result = try await assembler.image()
        let expected = frame(0, height: middle + 920)
        print("Accepted offsets", heights, "result", result.width, result.height)
        guard heights == [0, 86, 212, 376, 488, 650, 840, 920],
              result.height == expected.height, rgb(result) == rgb(expected) else {
            let actual = rgb(result), target = rgb(expected)
            let diff = zip(actual,target).enumerated().filter { $0.element.0 != $0.element.1 }
            print("FAIL",diff.count, diff.prefix(2), diff.suffix(2))
            exit(1)
        }
        print("PASS: overlap, exact RGB output, paused, reversed and skipped frames, header and footer")
    }
}
