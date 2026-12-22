// Run with ./Tests/run.sh --recording. The test-only entry point in the
// generated adapter accepts a private window owned by this process.
// Never use the desktop capture entry point for this test.
import AppKit
@preconcurrency import ScreenCaptureKit

@main struct StopCaptureTest {
    @MainActor static func main() {
        guard CommandLine.arguments.count == 2 else { exit(64) }
        guard CGPreflightScreenCaptureAccess() else {
            print("SKIP: no screen recording permission. No permissions requested.")
            exit(77)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                try await run(destination: URL(fileURLWithPath: CommandLine.arguments[1]))
                print("PASS: synthetic window captured, recording finalized and callback returned.")
                exit(0)
            } catch {
                print("FAIL: \(error)")
                exit(1)
            }
        }
        app.run()
    }

    @MainActor static func run(destination: URL) async throws {
        guard let display = NSScreen.screens.first else { exit(77) }
        let rect = CGRect(x: display.frame.midX - 160, y: display.frame.midY - 90, width: 320, height: 180)
        let window = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.hasShadow = false
        window.isOpaque = true
        window.ignoresMouseEvents = true
        window.backgroundColor = .systemBlue
        window.title = "Synthetic recording fixture"
        window.setFrame(rect, display: false)
        let desktop = Int(CGWindowLevelForKey(.desktopWindow))
        window.level = NSWindow.Level(rawValue: desktop - 1)
        let patch = NSView(frame: CGRect(origin: .zero, size: rect.size))
        patch.wantsLayer = true
        patch.layer?.backgroundColor = NSColor.orange.cgColor
        window.contentView = patch
        guard window.level.rawValue < desktop else {
            print("SKIP: test window would be visible.")
            exit(77)
        }
        window.orderFrontRegardless()
        window.display()
        defer { window.orderOut(nil); window.close() }
        try await Task.sleep(for: .milliseconds(160))
        let own = try await SCShareableContent.currentProcess
        guard let fixture = own.windows.first(where: {
            $0.owningApplication?.processID == getpid() && Int($0.windowID) == window.windowNumber
        }) else {
            throw NSError(domain: "No synthetic window in current process", code: 1)
        }
        let recorder = InlineRecorder()
        let animation = Task { @MainActor in
            for i in 0..<200 {
                patch.layer?.backgroundColor = (i.isMultiple(of: 2) ? NSColor.orange : NSColor.blue).cgColor
                window.display()
                try await Task.sleep(for: .milliseconds(65))
            }
        }
        defer { animation.cancel() }
        try await recorder.startSynthetic(window: fixture, destination: destination)
        try await Task.sleep(for: .milliseconds(1300))
        try await recorder.stop()
        // Keep the event loop alive to catch callbacks delivered after writer finalization.
        try await Task.sleep(for: .milliseconds(500))
        let metadata = try destination.resourceValues(forKeys: [.fileSizeKey])
        guard (metadata.fileSize ?? 0) > 0 else { throw NSError(domain: "Empty synthetic MP4", code: 2) }
    }
}
