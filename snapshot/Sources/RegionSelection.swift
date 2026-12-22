import AppKit
import CaptureKit

/// One per display. Both the initial selection and the editor use screen-local
/// AppKit points, with the origin at the bottom left.
@MainActor
final class RegionSelection: NSView {
    var onSelection: ((CGRect) -> Void)?
    var onCancel: (() -> Void)?
    var isFrozen = false {
        didSet {
            guard oldValue != isFrozen else { return }
            anchor = nil
            preview = nil
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
            if isFrozen { NSCursor.arrow.set() }
        }
    }

    private let image: CGImage
    private let windowFrames: [CGRect]
    private var tracking: NSTrackingArea?
    private var anchor: CGPoint?
    private var preview: CGRect? {
        didSet {
            if oldValue != preview { needsDisplay = true }
        }
    }

    init(frame: NSRect, image: CGImage) {
        self.image = image
        self.windowFrames = Self.visibleWindows()
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { !isFrozen }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { !isFrozen }
    override func hitTest(_ point: NSPoint) -> NSView? {
        isFrozen ? nil : super.hitTest(point)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window, !isFrozen else { return }
        window.acceptsMouseMovedEvents = true
        window.makeFirstResponder(self)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if !isFrozen { addCursorRect(bounds, cursor: .crosshair) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved, .cursorUpdate],
            owner: self, userInfo: nil
        )
        tracking = area
        addTrackingArea(area)
    }

    override func cursorUpdate(with event: NSEvent) {
        if !isFrozen { NSCursor.crosshair.set() }
    }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }

    override func mouseMoved(with event: NSEvent) {
        guard !isFrozen, anchor == nil else { return }
        preview = windowRect(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        if !isFrozen, anchor == nil { preview = nil }
    }

    override func mouseDown(with event: NSEvent) {
        guard !isFrozen else { return }
        window?.makeKey()
        window?.makeFirstResponder(self)
        anchor = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard !isFrozen, let anchor else { return }
        preview = selection(from: anchor, event: event)
    }

    override func mouseUp(with event: NSEvent) {
        guard !isFrozen, let start = anchor else { return }
        anchor = nil
        let rect = selection(from: start, event: event)
        preview = rect
        onSelection?(rect)
    }

    private func selection(from start: CGPoint, event: NSEvent) -> CGRect {
        let end = convert(event.locationInWindow, from: nil)
        if abs(start.x - end.x) < 3, abs(start.y - end.y) < 3 {
            return windowRect(at: start) ?? bounds
        }
        return CaptureSelectionGeometry.rect(
            from: start, to: end, in: bounds, minSize: CGSize(width: 24, height: 24),
            aspectRatio: event.modifierFlags.contains(.shift) ? 1 : 0
        ).integral.intersection(bounds)
    }

    override func keyDown(with event: NSEvent) {
        guard !isFrozen else { return }
        if event.keyCode == 53 { onCancel?() }
        else { super.keyDown(with: event) }
    }

    override func cancelOperation(_ sender: Any?) {
        if !isFrozen { onCancel?() }
    }

    override func rightMouseDown(with event: NSEvent) {
        if !isFrozen { onCancel?() }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.interpolationQuality = .none
        context.draw(image, in: bounds)
        guard !isFrozen else { return }

        context.setFillColor(NSColor.black.withAlphaComponent(0.37).cgColor)
        context.addRect(bounds)
        if let preview { context.addRect(preview) }
        context.fillPath(using: .evenOdd)
        guard let preview else { return }
        context.setStrokeColor(NSColor.white.withAlphaComponent(0.94).cgColor)
        context.stroke(preview.insetBy(dx: 0.5, dy: 0.5), width: 1)

        let pixels = CaptureDisplayGeometry.frozenImageCropRect(
            screenLocalRect: preview, screenSize: bounds.size,
            imageSize: CGSize(width: image.width, height: image.height)
        )
        let label = NSAttributedString(
            string: CaptureSelectionChromeLayout.dimensionText(for: pixels.size) + " px",
            attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
                         .foregroundColor: NSColor.white]
        )
        let size = CGSize(width: ceil(label.size().width) + 16, height: ceil(label.size().height) + 8)
        let origin = CaptureSelectionChromeLayout.dimensionHUDOrigin(
            selectionRect: preview, hudSize: size, in: bounds
        )
        NSColor.black.withAlphaComponent(0.78).setFill()
        NSBezierPath(roundedRect: CGRect(origin: origin, size: size), xRadius: 5, yRadius: 5).fill()
        label.draw(at: CGPoint(x: origin.x + 8, y: origin.y + 4))
    }

    private func windowRect(at point: CGPoint) -> CGRect? {
        guard let window, bounds.contains(point) else { return nil }
        let screenPoint = window.convertPoint(toScreen: convert(point, to: nil))
        guard let frame = windowFrames.first(where: { $0.contains(screenPoint) }) else { return nil }
        let rect = convert(window.convertFromScreen(frame), from: nil).integral.intersection(bounds)
        return rect.width >= 24 && rect.height >= 24 ? rect : nil
    }

    /// Window Server returns front-to-back rects measured down from the primary
    /// screen's top. Convert once, without assuming a secondary display is at y=0.
    private static func visibleWindows() -> [CGRect] {
        guard let top = NSScreen.screens.first?.frame.maxY,
              let windows = CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
              ) as? [[String: Any]] else { return [] }
        return windows.compactMap { info in
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  (info[kCGWindowOwnerPID as String] as? Int32) != ProcessInfo.processInfo.processIdentifier,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let value = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: value as CFDictionary),
                  rect.width >= 24, rect.height >= 24 else { return nil }
            return CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height)
        }
    }
}
