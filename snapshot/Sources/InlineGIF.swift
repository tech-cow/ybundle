import AVFoundation
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum InlineGIF {
    private struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
        init(_ message: String) { self.message = message }
    }

    static func convert(source: URL, destination: URL) async throws {
        let files = FileManager.default
        guard source.isFileURL, destination.isFileURL, files.isReadableFile(atPath: source.path) else {
            throw Failure("无法读取本地录屏文件")
        }
        guard !files.fileExists(atPath: destination.path) else {
            throw Failure("已存在同名文件，未覆盖")
        }
        let temp = destination.deletingLastPathComponent().appendingPathComponent(".inline-\(UUID()).gif")
        defer { try? files.removeItem(at: temp) }

        do {
            try await render(source: source, to: temp)
        } catch let error as Failure {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as CocoaError where error.isFileError {
            throw Failure("无法读写文件，请检查录屏文件和可用磁盘空间")
        } catch {
            throw Failure("无法解码录屏，请检查原视频是否完整")
        }
        try Task.checkCancellation()
        // Commit only a finalized file, without a race if another save used this name.
        guard renamex_np(temp.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            throw Failure(errno == EEXIST ? "已存在同名文件，未覆盖" : "无法将 GIF 保存到目标位置")
        }
    }

    private static func render(source: URL, to output: URL) async throws {
        let asset = AVURLAsset(url: source)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0,
              let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw Failure("录屏中没有可转换的视频帧")
        }
        let (size, transform) = try await track.load(.naturalSize, .preferredTransform)
        let bounds = CGRect(origin: .zero, size: size).applying(transform)
        let edge = min(960, max(bounds.width, bounds.height))
        guard edge > 0 else { throw Failure("录屏尺寸无效") }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: edge, height: edge)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero

        let fps = 12
        guard duration * Double(fps) < Double(Int.max) else { throw Failure("录屏时长无效") }
        let count = max(1, Int((duration * Double(fps)).rounded()))
        guard FileManager.default.createFile(atPath: output.path, contents: nil) else {
            throw Failure("无法创建 GIF，请检查保存位置")
        }
        let file = try FileHandle(forWritingTo: output)
        defer { try? file.close() }
        // GIF delays use centiseconds. Rounding the boundaries keeps 12 frames at one second.
        func ticks(_ frame: Int) -> Int { (frame * 100 + fps / 2) / fps }
        for index in 0..<count {
            try Task.checkCancellation()
            let time = CMTime(value: CMTimeValue(index), timescale: CMTimeScale(fps))
            let frame = try await generator.image(at: time).image
            let position = index % fps
            let delay = UInt8(ticks(position + 1) - ticks(position))
            try autoreleasepool {
                let bytes = try encode(frame, delay: delay, first: index == 0)
                try file.write(contentsOf: bytes)
            }
        }
        try file.write(contentsOf: Data([0x3b]))
        try file.synchronize()
    }

    // A multi-image ImageIO destination retains all input frames until finalization.
    // Encode one opaque video frame at a time and stream the resulting GIF89a blocks.
    // https://www.w3.org/Graphics/GIF/spec-gif89a.txt (sections 18–23)
    private static func encode(_ image: CGImage, delay: UInt8, first: Bool) throws -> Data {
        let failure = Failure("无法编码 GIF 画面")
        let buffer = NSMutableData()
        guard let encoder = CGImageDestinationCreateWithData(
            buffer, UTType.gif.identifier as CFString, 1, nil
        ) else { throw failure }
        CGImageDestinationAddImage(encoder, image, nil)
        guard CGImageDestinationFinalize(encoder) else { throw failure }

        // The 13-byte header and screen descriptor precede the global color table.
        let data = buffer as Data
        guard data.count > 13, data[0..<3] == Data("GIF".utf8), data.last == 0x3b else { throw failure }
        let colors = data[10] & 7
        let tableEnd = 13 + (data[10] & 0x80 == 0 ? 0 : 3 << (Int(colors) + 1))
        var offset = tableEnd
        // Skip optional extension blocks. Video timing and looping are set below.
        while offset < data.count, data[offset] == 0x21 {
            offset += 2
            while offset < data.count {
                let length = Int(data[offset])
                offset += 1 + length
                if length == 0 { break }
            }
        }
        guard offset + 11 < data.count, data[offset] == 0x2c else { throw failure }

        var block = Data()
        if first {
            block.append(contentsOf: "GIF89a".utf8)
            block.append(data[6..<tableEnd])
            block.append(contentsOf: [0x21, 0xff, 11])
            block.append(contentsOf: "NETSCAPE2.0".utf8)
            block.append(contentsOf: [3, 1, 0, 0, 0]) // Repeat forever.
        }
        block.append(contentsOf: [0x21, 0xf9, 4, 4, delay, 0, 0, 0])
        // Keep each later frame's palette local. The compressed pixels are unchanged.
        let flags = data[offset + 9]
        if flags & 0x80 != 0 || (first && tableEnd > 13) {
            block.append(data[offset..<(data.count - 1)])
        } else {
            guard tableEnd > 13 else { throw failure }
            block.append(data[offset..<(offset + 9)])
            block.append((flags & 0x40) | 0x80 | colors)
            block.append(data[13..<tableEnd])
            block.append(data[(offset + 10)..<(data.count - 1)])
        }
        return block
    }
}
