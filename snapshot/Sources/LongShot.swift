import AppKit
import CaptureKit
@preconcurrency import ScreenCaptureKit

private struct ScrollProblem: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Runs Vision and bitmap compositing off the main actor. Only the last
/// accepted viewport is compared, so reversing and then returning adds nothing.
actor LongShotAssembler {
    private let stitcher = ScrollStitcher()
    private var reference: CGImage?
    private var fixed: ScrollCaptureController.FixedRegions?
    private var count = 0
    private var width = 0
    private var ceiling = 0
    private(set) var full = false

    func append(_ frame: CGImage) throws -> (Int, Int)? {
        try autoreleasepool {
            if count == 0 {
                width = frame.width
                // A stitched bitmap and the new output can coexist during a merge.
                ceiling = min(30_000, 32_000_000 / max(1, width))
                guard width >= 32, frame.height >= 64, frame.height <= ceiling else {
                    throw ScrollProblem("请重新框选合适的滚动区域。")
                }
                reference = try preview(frame)
                stitcher.setInitialFrame(frame)
                count = 1
                return (1, frame.height)
            }
            guard !full, let previous = reference else { return nil }
            guard frame.width == width, frame.height == previous.height else {
                throw ScrollProblem("屏幕比例已改变，请重新框选。")
            }
            let next = try preview(frame)
            if let a = previous.dataProvider?.data, let b = next.dataProvider?.data, CFEqual(a, b) {
                return nil
            }
            var regions = fixed ?? .detect(frame1: previous, frame2: next)
            // Leave a short safety strip at the bottom even if a caret or
            // scrollbar obscured the true boundary of a sticky footer.
            regions.footer = max(regions.footer, frame.height / 12)
            guard let delta = ScrollCaptureController.verticalOffset(
                from: previous, to: next, ignoring: regions
            ), delta >= 3,
                delta < frame.height - regions.header - regions.footer - 12,
                Self.overlaps(previous, next, delta: delta, regions: regions)
            else { return nil }
            guard stitcher.totalHeight + delta <= ceiling else {
                full = true
                return nil
            }
            if fixed == nil {
                fixed = regions
                stitcher.setFooterHeight(regions.footer)
            }
            guard case .stitched = stitcher.stitch(newFrame: frame, detectedOffset: delta) else {
                throw ScrollProblem("拼接长截图失败，请缩小选区。")
            }
            reference = next
            count += 1
            return (count, stitcher.totalHeight)
        }
    }

    func image() throws -> CGImage {
        guard let image = stitcher.mergedImage, image.height == stitcher.totalHeight else {
            throw ScrollProblem("没有生成完整长截图。")
        }
        return image
    }

    /// Suppress edge scrollbars and normalize differing pixel formats of the
    /// original screenshot and subsequent captures. Preserve all vertical rows.
    private func preview(_ frame: CGImage) throws -> CGImage {
        let inset = min(32, frame.width / 25)
        let size = min(frame.width - 2 * inset, 384)
        guard let crop = frame.cropping(to: CGRect(x: inset, y: 0, width: frame.width - 2 * inset, height: frame.height)),
              let ctx = CGContext(data: nil, width: size, height: frame.height, bitsPerComponent: 8,
                                  bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw ScrollProblem("无法准备滚动截图。")
        }
        ctx.interpolationQuality = .low
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: size, height: frame.height))
        guard let image = ctx.makeImage() else { throw ScrollProblem("无法读取选区。") }
        return image
    }

    /// Vision may suggest a shift for unrelated frames. Verify the claimed
    /// overlap against the unshifted pair before adding any rows.
    private static func overlaps(_ a: CGImage, _ b: CGImage, delta: Int,
                                 regions: ScrollCaptureController.FixedRegions) -> Bool {
        guard let da = a.dataProvider?.data, let db = b.dataProvider?.data,
              let pa = CFDataGetBytePtr(da), let pb = CFDataGetBytePtr(db) else { return false }
        let first = regions.header
        let end = a.height - regions.footer - delta
        var aligned = 0, baseline = 0, samples = 0
        for y in stride(from: first, to: end, by: max(1, (end - first) / 100)) {
            let old = pa + y * a.bytesPerRow
            let shifted = pa + (y + delta) * a.bytesPerRow
            let current = pb + y * b.bytesPerRow
            for x in stride(from: 0, to: a.width, by: max(1, a.width / 96)) {
                for i in (x * 4)..<(x * 4 + 3) {
                    let value = Int(current[i])
                    aligned += abs(Int(shifted[i]) - value)
                    baseline += abs(Int(old[i]) - value)
                    samples += 1
                }
            }
        }
        return samples > 0 && baseline > samples / 5 && aligned * 10 < baseline * 7
    }
}

@MainActor
final class LongShot {
    var progress: ((Int, Int) -> Void)?
    var onError: ((Error) -> Void)?
    private var task: Task<CGImage, Error>?
    private var session: UUID?
    private var finishing = false

    func start(screen: NSScreen, selection: NSRect, initial: CGImage) async throws {
        guard session == nil else { throw ScrollProblem("长截图已启动。") }
        guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              CGRect(origin: .zero, size: screen.frame.size).contains(selection.standardized) else {
            throw ScrollProblem("选区不在当前屏幕内。")
        }
        let token = UUID()
        session = token
        finishing = false
        let assembler = LongShotAssembler()
        do {
            _ = try await assembler.append(initial)
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            try Task.checkCancellation()
            guard session == token else { throw CancellationError() }
            guard let display = content.displays.first(where: { $0.displayID == id.uint32Value }),
                  display.frame.size == screen.frame.size else {
                throw ScrollProblem("显示器已改变，请重新框选。")
            }
            let app = content.applications.first { $0.processID == getpid() }
                ?? content.windows.lazy.compactMap(\.owningApplication).first { $0.processID == getpid() }
            guard let app else { throw ScrollProblem("无法从截图中排除工具栏。") }
            let filter = SCContentFilter(display: display, excludingApplications: [app], exceptingWindows: [])
            let config = SCStreamConfiguration()
            config.sourceRect = ScrollCaptureGeometry.topLeftCaptureRect(
                screenLocalSelection: selection, screenHeight: screen.frame.height
            )
            config.width = initial.width
            config.height = initial.height
            config.captureResolution = .best
            config.showsCursor = false
            task = Task { @MainActor [weak self] in
                do {
                    var failures = 0
                    while !Task.isCancelled {
                        try await Task.sleep(for: .milliseconds(100))
                        guard self?.session == token else { throw CancellationError() }
                        let last = self?.finishing == true
                        let frame: CGImage
                        do {
                            frame = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                            failures = 0
                        } catch {
                            failures += 1
                            if last { break }
                            if failures < 3 { continue }
                            throw error
                        }
                        try Task.checkCancellation()
                        if let (count, height) = try await assembler.append(frame), self?.session == token {
                            self?.progress?(count, height)
                        }
                        if last { break }
                        if await assembler.full { break }
                    }
                    try Task.checkCancellation()
                    return try await assembler.image()
                } catch {
                    if self?.session == token, self?.finishing == false, !Task.isCancelled {
                        self?.onError?(error)
                    }
                    throw error
                }
            }
            progress?(1, initial.height)
        } catch {
            if session == token { session = nil }
            throw error
        }
    }

    func finish() async throws -> CGImage {
        guard let task, let token = session else { throw ScrollProblem("长截图尚未准备好。") }
        finishing = true
        defer { if session == token { cancel() } }
        let image = try await task.value
        guard session == token else { throw CancellationError() }
        return image
    }

    func cancel() {
        session = nil
        task?.cancel()
        task = nil
        finishing = false
    }
}
