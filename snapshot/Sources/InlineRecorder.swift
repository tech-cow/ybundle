import AppKit
import AVFoundation
@preconcurrency import ScreenCaptureKit

/// A single silent display crop. ScreenCaptureKit owns the H.264 encoder and MP4 writer.
@MainActor
final class InlineRecorder: NSObject, SCStreamDelegate, SCRecordingOutputDelegate {
    var onFailure: ((Error) -> Void)?

    private enum Phase { case idle, starting, recording, stopping }
    private var phase: Phase = .idle
    private var stream: SCStream?
    private var output: SCRecordingOutput?
    private var pending: CheckedContinuation<Void, Error>?
    private var watchdog: Task<Void, Never>?
    private var preparation: Task<Void, Never>?
    private var recordingID = UUID()
    private var temporaryURL: URL?
    private var destinationURL: URL?

    private struct Problem: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    /// Input is local to the selected display, not the desktop. ScreenCaptureKit
    /// takes logical points from the top left. Only the output size is in pixels.
    static func geometry(screenSize: CGSize, selection: CGRect, scale: CGFloat) throws
        -> (source: CGRect, width: Int, height: Int) {
        let rect = selection.standardized.intersection(CGRect(origin: .zero, size: screenSize))
        guard !rect.isNull, rect.width >= 2, rect.height >= 2, scale.isFinite, scale > 0 else {
            throw Problem("录制区域无效，请重新框选。")
        }
        let source = CGRect(x: rect.minX, y: screenSize.height - rect.maxY,
                            width: rect.width, height: rect.height)
        // Bound both the long edge and total pixel count, including portrait displays.
        let factor = min(scale, 3840 / max(rect.width, rect.height),
                         sqrt((3840 * 2160) / (rect.width * rect.height)))
        func even(_ points: CGFloat) -> Int { max(2, Int(points * factor / 2) * 2) }
        return (source, even(rect.width), even(rect.height))
    }

    func start(screen: NSScreen, selection: NSRect, destination: URL) async throws {
        guard phase == .idle else { throw Problem("已有录屏任务正在进行。") }
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            throw Problem("找不到要录制的屏幕。")
        }
        guard destination.isFileURL, !FileManager.default.fileExists(atPath: destination.path) else {
            throw Problem("请选择未被占用的本地 MP4 路径。")
        }
        try Task.checkCancellation()
        let displayID = number.uint32Value
        let size = screen.frame.size
        let screenScale = screen.backingScaleFactor
        let id = UUID()
        recordingID = id
        destinationURL = destination
        let file = destination.deletingLastPathComponent().appendingPathComponent(".inline-\(id).mp4")
        temporaryURL = file
        phase = .starting
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending = continuation
                setDeadline(seconds: 15, message: "启动录屏超时，请检查屏幕录制权限。")
                preparation = Task { @MainActor [weak self] in
                    do {
                        let content = try await SCShareableContent.excludingDesktopWindows(
                            false, onScreenWindowsOnly: false
                        )
                        guard let self, self.recordingID == id, self.phase == .starting else { return }
                        guard let display = content.displays.first(where: { $0.displayID == displayID }),
                              display.frame.size == size else {
                            throw Problem("显示器已移除或分辨率改变，请重新框选。")
                        }
                        let ownApp = content.applications.first { $0.processID == getpid() }
                            ?? content.windows.lazy.compactMap(\.owningApplication).first { $0.processID == getpid() }
                        guard let ownApp else { throw Problem("无法排除录屏工具栏，请重试。") }
                        let filter = SCContentFilter(display: display, excludingApplications: [ownApp],
                                                     exceptingWindows: [])
                        let scale = filter.pointPixelScale > 0 ? CGFloat(filter.pointPixelScale) : screenScale
                        let crop = try Self.geometry(screenSize: size, selection: selection, scale: scale)
                        let config = SCStreamConfiguration()
                        config.sourceRect = crop.source
                        config.width = crop.width
                        config.height = crop.height
                        config.minimumFrameInterval = CMTime(value: 1, timescale: Int32(Profile.active.recordingFPS))
                        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                        config.showsCursor = false
                        config.showMouseClicks = false
                        config.capturesAudio = false
                        config.captureMicrophone = false
                        config.queueDepth = 5
                        let writer = SCRecordingOutputConfiguration()
                        writer.outputURL = file
                        writer.videoCodecType = .h264
                        writer.outputFileType = .mp4
                        let output = SCRecordingOutput(configuration: writer, delegate: self)
                        let stream = SCStream(filter: filter, configuration: config, delegate: self)
                        try stream.addRecordingOutput(output)
                        self.output = output
                        self.stream = stream
                        try await stream.startCapture()
                        // A delayed framework callback must not revive a timed-out session.
                        if self.recordingID != id { try? await stream.stopCapture() }
                    } catch {
                        guard let self, self.recordingID == id else { return }
                        self.fail(error)
                    }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, self.recordingID == id, self.phase == .starting else { return }
                self.fail(CancellationError())
            }
        }
    }

    func stop() async throws {
        guard phase == .recording, let stream else { throw Problem("没有正在进行的录屏。") }
        phase = .stopping
        let id = recordingID
        // The stream can stop before the writer closes. Only didFinishRecording
        // publishes the file and resolves the successful stop.
        try await withCheckedThrowingContinuation { continuation in
            pending = continuation
            setDeadline(seconds: 20, message: "录屏文件写入超时。")
            stream.stopCapture { @Sendable [weak self] error in
                guard let error else { return }
                Task { @MainActor [weak self] in
                    guard let self, self.recordingID == id else { return }
                    self.fail(error)
                }
            }
        }
    }

    private func setDeadline(seconds: Int, message: String) {
        watchdog?.cancel()
        watchdog = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.fail(Problem(message))
        }
    }

    private func reset() {
        watchdog?.cancel()
        watchdog = nil
        preparation?.cancel()
        preparation = nil
        phase = .idle
        recordingID = UUID()
        output = nil
        stream = nil
        pending = nil
        temporaryURL = nil
        destinationURL = nil
    }

    private func fail(_ error: Error) {
        guard phase != .idle else { return }
        let wait = pending
        let activeStream = stream
        let file = temporaryURL
        reset()
        activeStream?.stopCapture(completionHandler: nil)
        if let file { try? FileManager.default.removeItem(at: file) }
        if let wait { wait.resume(throwing: error) }
        else { onFailure?(error) }
    }

    nonisolated func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {
        let id = ObjectIdentifier(recordingOutput)
        Task { @MainActor [weak self] in
            guard let self, self.output.map(ObjectIdentifier.init) == id, self.phase == .starting else { return }
            self.phase = .recording
            self.watchdog?.cancel()
            self.watchdog = nil
            self.preparation = nil
            let wait = self.pending
            self.pending = nil
            wait?.resume()
        }
    }

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        let id = ObjectIdentifier(recordingOutput)
        Task { @MainActor [weak self] in
            guard let self, self.output.map(ObjectIdentifier.init) == id else { return }
            guard let file = self.temporaryURL, let destination = self.destinationURL else { return }
            do {
                let values = try file.resourceValues(forKeys: [.fileSizeKey])
                guard (values.fileSize ?? 0) > 0 else { throw Problem("录屏没有生成有效视频。") }
                try FileManager.default.moveItem(at: file, to: destination)
                let wait = self.pending
                let expected = self.phase == .stopping
                self.reset()
                if expected { wait?.resume() }
                else {
                    let error = Problem("录屏提前结束，已保存到 \(destination.lastPathComponent)。")
                    if let wait { wait.resume(throwing: error) }
                    else { self.onFailure?(error) }
                }
            } catch { self.fail(error) }
        }
    }

    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        let id = ObjectIdentifier(recordingOutput)
        Task { @MainActor [weak self] in
            guard let self, self.output.map(ObjectIdentifier.init) == id else { return }
            self.fail(error)
        }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        let id = ObjectIdentifier(stream)
        Task { @MainActor [weak self] in
            guard let self, self.stream.map(ObjectIdentifier.init) == id else { return }
            self.fail(error)
        }
    }
}
