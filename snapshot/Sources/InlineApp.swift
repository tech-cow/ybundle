import AppKit
import Carbon
import CaptureKit
import AnnotationKit
import UniformTypeIdentifiers

@main
@MainActor
enum InlineApp {
    static func main() {
        if CommandLine.arguments.contains("--export-config") {
            do { FileHandle.standardOutput.write(try Profile.active.effectiveProfile().encoded()); print() }
            catch { print("Profile export failed"); exit(1) }
            return
        }
        if let i = CommandLine.arguments.firstIndex(of:"--check-config") {
            guard i + 1 < CommandLine.arguments.count,
                  (try? Profile.load(URL(fileURLWithPath:CommandLine.arguments[i+1]))) != nil
            else { print("Invalid configuration"); exit(1) }
            print("Valid Snapshot configuration")
            return
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        if let index = CommandLine.arguments.firstIndex(of: "--self-test"), CommandLine.arguments.count > index + 1 {
            InlineChecks.run(directory: URL(fileURLWithPath: CommandLine.arguments[index + 1]))
            return
        }
        if CommandLine.arguments.contains("--check-ocr") {
            Task { @MainActor in
                guard let source = InlineChecks.sample(size:CGSize(width:720,height:316), scale:2) else { exit(1) }
                do {
                    let text = try await InlineText.read(source)
                    print(text)
                    guard text.contains("工具调用"), text.contains("10") else { exit(2) }
                    print("PASS local OCR sample")
                    exit(0)
                } catch { print(error);exit(3) }
            }
            RunLoop.main.run()
            return
        }
        if let index = CommandLine.arguments.firstIndex(of:"--check-recording-copy"),CommandLine.arguments.count > index+1 {
            let video = URL(fileURLWithPath:CommandLine.arguments[index+1])
            Task { @MainActor in
                do {try await RecordingCopy.check(source:video);exit(0)}
                catch {print("FAIL",error);exit(1)}
            }
            RunLoop.main.run()
            return
        }
        let driver = InlineDriver()
        app.delegate = driver
        withExtendedLifetime(driver) { app.run() }
    }
}

private final class CapturePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class InlineDriver: NSObject, NSApplicationDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var surfaces: [NSPanel] = []
    private var toolbar: CaptureAllInOneToolbarWindow?
    private var pins: [NSPanel] = []
    private var stopPanel: NSPanel?
    private var videoFile: URL?
    private var choosingClip: URL?
    private var convertingClip = false
    private var recorder: InlineRecorder?
    private var longShot: LongShot?
    private var scrollPanel: NSPanel?
    private var toast: ToastWindow?
    private var readingText = false
    private var busy = false
    private var exitAfterStop = false
    private var menuOpen = false
    private var shortcutArmed = false
    private var operation: UUID?
    private var settings: UserDefaults { .standard }
    private var screenAllowed: Bool { CGPreflightScreenCaptureAccess() }
    private var hotkeyLabel: String { "⇧⌘" + Profile.active.shortcutKey }
    private var image: NSImage? { NSImage(systemSymbolName: "viewfinder", accessibilityDescription: "Snapshot") }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Profile.active.apply()
        item.button?.target = self
        item.button?.action = #selector(pressed)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        resetItem()
        registerIfAvailable()


        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        if !CommandLine.arguments.contains("--background") && !shortcutArmed {
            DispatchQueue.main.async { self.showMenu() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if recorder == nil, operationsIdle { if screenAllowed { begin() } else { showMenu() } }
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if recorder != nil {
            exitAfterStop = true
            if !busy { stop() }
            return .terminateLater
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
        clearSelection()
    }

    @objc private func screenChanged() { if !surfaces.isEmpty { clearSelection() }; if longShot != nil { cancelLongShot() } }

    private func registerIfAvailable() {
        guard !shortcutArmed, screenAllowed, let letter = Profile.active.keyCode else { return }
        // Leave existing bindings alone and keep the menu bar available on conflict.
        if NSWorkspace.shared.runningApplications.contains(where: {
            $0.processIdentifier != getpid() && $0.bundleIdentifier == Bundle.main.bundleIdentifier
        }) { return }
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            return MainActor.assumeIsolated {
                Unmanaged<InlineDriver>.fromOpaque(context).takeUnretainedValue().hotkeyPressed()
                return noErr
            }
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { return }
        let id = EventHotKeyID(signature: 0x43494C4E, id: 1)
        shortcutArmed = RegisterEventHotKey(UInt32(letter), UInt32(cmdKey | shiftKey), id, GetApplicationEventTarget(), 0, &ref) == noErr
        resetItem()
    }

    private func hotkeyPressed() {
        if busy || convertingClip || choosingClip != nil { return }
        if longShot != nil { finishLongShot(); return }
        if recorder != nil { stop() }
        else if !surfaces.isEmpty { clearSelection() }
        else { begin() }
    }

    private func resetItem() {
        item.button?.title = ""
        item.button?.image = image
        item.button?.toolTip = "Snapshot · " + (shortcutArmed ? "截图并标注 \(hotkeyLabel)" : "点按截图，右键查看菜单")
    }

    @objc private func pressed() {
        if NSApp.currentEvent?.type == .rightMouseUp { showMenu() }
        else if longShot != nil { finishLongShot() }
        else if recorder != nil { stop() }
        else if operationsIdle { begin() }
    }

    private func showMenu() {
        guard let button = item.button, !menuOpen else { return }
        menuOpen = true
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Selector?, _ enabled: Bool = true) {
            let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.isEnabled = enabled
        }
        if longShot != nil {
            add("完成长截图并复制", #selector(finishLongShot), !busy)
            add("取消长截图", #selector(cancelLongShot))
        } else if recorder == nil {
            add("框选后标注或录屏" + (shortcutArmed ? "   \(hotkeyLabel)" : ""), #selector(begin), operationsIdle)
            if RecordingCopy.last != nil { add("再次复制上一段录屏…", #selector(recopy), operationsIdle) }
            add("试用工具栏（示例画面）", #selector(sample), operationsIdle)
            if !screenAllowed { add("允许截屏…", #selector(requestAccess)) }
            else if !shortcutArmed { add(hotkeyLabel + " 注册失败，检查快捷键冲突", nil, false) }
        } else { add("停止并复制…", #selector(stop), !busy) }
        if !pins.isEmpty { add("关闭贴图", #selector(closePins)) }
        menu.addItem(.separator())
        add("退出 Snapshot", #selector(quit))
        item.menu = menu
        button.performClick(nil)
        item.menu = nil
        menuOpen = false
    }

    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func requestAccess() {
        guard !screenAllowed else { return }
        if CGRequestScreenCaptureAccess() { registerIfAvailable(); return }
        guard let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else {return}
        NSWorkspace.shared.open(url)
    }

    private var operationsIdle: Bool { longShot == nil && !busy && !convertingClip && choosingClip == nil && operation == nil && surfaces.isEmpty && recorder == nil }

    private func message(_ title: String, _ details: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = details
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc private func begin() {
        guard operationsIdle else { return }
        guard screenAllowed else { requestAccess(); return }
        let token = UUID()
        operation = token
        Task {
            try? await Task.sleep(for: .milliseconds(80))
            let displays = NSScreen.screens
            var frames: [(NSScreen, CGImage)] = []
            do {
                for screen in displays {
                    guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { continue }
                    let capture = try await ScreenCaptureManager.captureFullscreen(displayID: number.uint32Value)
                    if capture.displayID == number.uint32Value { frames.append((screen, capture.image)) }
                }
                guard operation == token else { return }
                operation = nil
                if frames.isEmpty { throw CocoaError(.fileReadUnknown) }
                present(frames)
            } catch {
                operation = nil
                message("无法截取屏幕",error.localizedDescription)
            }
        }
    }

    @objc private func sample() {
        guard operationsIdle, let screen = NSScreen.main else { return }
        let scale = screen.backingScaleFactor
        guard let sampleImage = InlineChecks.sample(size: screen.frame.size, scale: scale) else { return }
        present([(screen,sampleImage)], sample: true)
    }

    private func present(_ screens: [(NSScreen, CGImage)], sample: Bool = false) {
        for (screen, img) in screens {
            let panel = CapturePanel(contentRect: screen.frame, styleMask: [.borderless,.nonactivatingPanel], backing: .buffered, defer: false)
            panel.level = .screenSaver - 1
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            let view = RegionSelection(frame: NSRect(origin:.zero,size:screen.frame.size), image: img)
            view.onCancel = { [weak self] in self?.clearSelection() }
            view.onSelection = { [weak self,weak panel] rect in
                guard let self, let panel, self.toolbar == nil else {return}
                self.select(rect:rect, image:img, screen:screen, panel:panel, sample:sample)
            }
            panel.contentView = view
            surfaces.append(panel)
            panel.orderFrontRegardless()
            if screen.frame.contains(NSEvent.mouseLocation) { panel.makeKey() }
            if sample {
                let size = CGSize(width: min(720,screen.frame.width-42), height:min(316,screen.frame.height-130))
                view.onSelection?(CGRect(x:(screen.frame.width-size.width)/2,y:(screen.frame.height-size.height)/2,width:size.width,height:size.height))
            }
        }
    }

    private func select(rect: NSRect, image: CGImage, screen: NSScreen, panel: NSPanel, sample: Bool) {
        for other in surfaces where other !== panel { other.orderOut(nil); other.close() }
        surfaces = [panel]
        panel.ignoresMouseEvents = true
        (panel.contentView as? RegionSelection)?.isFrozen = true
        let bar = CaptureAllInOneToolbarWindow(selectionRect:rect,screen:screen,presets:[.freeform],activePreset:.freeform,frozenImage:image)
        toolbar = bar
        bar.onCancel = { [weak self] in self?.clearSelection() }
        bar.onCopyRendered = { [weak self] result, _ in
            guard let self else {return}
            if InlineChecks.copy(result, to: .general) { self.clearSelection() } else { NSSound.beep() }
        }
        bar.onSaveRendered = { [weak self] result, _ in self?.save(result) }
        bar.onPinRendered = { [weak self] result, area in self?.pin(result, frame:area.offsetBy(dx:screen.frame.minX,dy:screen.frame.minY)) }
        bar.onOCRRendered = { [weak self] result,_ in self?.copyText(result,screen:screen) }
        bar.onScrolling = { [weak self, weak bar] area in
            guard let self, let first = bar?.annotationOverlay?.session?.sourceImage else { return }
            if sample {
                self.clearSelection()
                self.notify("请在实际的网页或聊天中使用长截图",screen:screen)
            } else {
                self.beginLongShot(initial:first, screen:screen, selection:area)
            }
        }
        bar.onRecording = { [weak self] area in
            guard let self else {return}
            if sample {
                self.clearSelection()
                self.message("示例仅用于试画","点菜单栏的取景框，框选实际画面后再点红色录制键。")
                return
            }
            self.record(screen:screen, rect:area)
        }
        bar.show()
        bar.annotationOverlay?.focusCanvas()
    }

    private func clearSelection() {
        operation = nil
        readingText = false
        toolbar?.close()
        toolbar = nil
        surfaces.forEach { $0.orderOut(nil); $0.close() }
        surfaces.removeAll()
    }

    private func notify(_ text:String, screen:NSScreen? = nil, warning:Bool = false) {
        toast?.orderOut(nil)
        let feedback = ToastWindow(message:text, icon:warning ? "info.circle.fill" : "checkmark.circle.fill", iconColor:warning ? .systemOrange : .systemGreen, screen:screen)
        feedback.level = .screenSaver + 5
        feedback.ignoresMouseEvents = true
        toast = feedback
        feedback.show()
    }

    private func copyText(_ img:CGImage,screen:NSScreen) {
        guard !readingText, let current = toolbar else { return }
        readingText = true
        Task {
            do {
                let text = try await InlineText.read(img)
                guard toolbar === current else { return }
                readingText = false
                guard !text.isEmpty else {notify("没有识别到文字",screen:screen,warning:true); return}
                let board = NSPasteboard.general
                board.clearContents()
                guard board.setString(text,forType:.string) else { NSSound.beep(); return }
                clearSelection()
                notify("已复制选区文字",screen:screen)
            } catch {
                guard toolbar === current else {return}
                readingText = false
                notify("识别失败，可重新框选",screen:screen,warning:true)
            }
        }
    }

    private func beginLongShot(initial:CGImage,screen:NSScreen,selection:NSRect) {
        guard longShot == nil, recorder == nil, !busy else { return }
        clearSelection()
        let shot = LongShot()
        longShot = shot
        busy = true
        let size = NSSize(width:348,height:42)
        let panel = NSPanel(contentRect:NSRect(origin:.zero,size:size),styleMask:[.nonactivatingPanel,.borderless],backing:.buffered,defer:false)
        panel.level = .floating
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        let bg = NSVisualEffectView(frame:NSRect(origin:.zero,size:size))
        bg.material = .popover
        bg.state = .active
        bg.wantsLayer = true
        bg.layer?.cornerRadius = 10
        bg.layer?.masksToBounds = true
        let status = NSTextField(labelWithString:"正在准备…")
        status.frame = NSRect(x:12,y:12,width:166,height:19)
        status.font = .monospacedDigitSystemFont(ofSize:12,weight:.medium)
        let cancel = NSButton(title:"取消",target:self,action:#selector(cancelLongShot))
        cancel.frame = NSRect(x:175,y:6,width:66,height:30)
        let done = NSButton(title:"完成并复制",target:self,action:#selector(finishLongShot))
        done.frame = NSRect(x:237,y:6,width:105,height:30)
        done.isEnabled = false
        bg.addSubview(status)
        bg.addSubview(cancel)
        bg.addSubview(done)
        panel.contentView = bg
        let global = selection.offsetBy(dx:screen.frame.minX,dy:screen.frame.minY)
        panel.setFrameOrigin(CaptureChromeLayout.chromePlacement(selection:global, visibleFrame:screen.visibleFrame, chromeSize:size).frame.origin)
        panel.orderFrontRegardless()
        scrollPanel = panel
        item.button?.image = nil
        item.button?.title = "完成长截图"
        shot.progress = { [weak status] _,height in status?.stringValue = "向下滚动 · " + String(height) + " px" }
        shot.onError = { [weak self,weak shot] error in
            guard let self, let shot, longShot === shot else {return}
            cancelLongShot()
            message("无法继续拼接",error.localizedDescription)
        }
        Task {
            do {
                try await Task.sleep(for:.milliseconds(130))
                guard self.longShot === shot else {return}
                try await shot.start(screen:screen,selection:selection,initial:initial)
                guard self.longShot === shot else {shot.cancel();return}
                status.stringValue = "向下滚动 · " + String(initial.height) + " px"
                done.isEnabled = true
                busy = false
            } catch {
                guard self.longShot === shot else {return}
                cancelLongShot()
                message("长截图启动失败",error.localizedDescription)
            }
        }
    }

    @objc private func cancelLongShot() {
        let previous = longShot
        longShot = nil
        previous?.cancel()
        scrollPanel?.close()
        scrollPanel = nil
        busy = false
        resetItem()
    }

    @objc private func finishLongShot() {
        guard let shot = longShot, !busy else {return}
        busy = true
        Task {
            do {
                let image = try await shot.finish()
                guard longShot === shot else {return}
                cancelLongShot()
                if InlineChecks.copy(image,to:.general) { notify("已复制长截图 · " + String(image.height) + " px") }
                else { save(image) }
            } catch {
                guard longShot === shot else {return}
                cancelLongShot()
                message("长截图未完成",error.localizedDescription)
            }
        }
    }

    private func save(_ image: CGImage) {
        guard let png = NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:]) else { NSSound.beep(); return }
        surfaces.forEach { $0.orderOut(nil) }
        toolbar?.close()
        toolbar = nil
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "截图-" + stamp + ".png"
        NSApp.activate(ignoringOtherApps:true)
        if panel.runModal() == .OK, let url = panel.url {
            do {try png.write(to:url, options:.atomic)}
            catch { _ = InlineChecks.copy(image,to:.general); message("保存失败，图片已复制",error.localizedDescription) }
        }
        clearSelection()
    }

    private func pin(_ image: CGImage, frame: NSRect) {
        clearSelection()
        let panel = NSPanel(contentRect:frame,styleMask:[.nonactivatingPanel,.borderless],backing:.buffered,defer:false)
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        let view = PinImageView(frame: NSRect(origin:.zero,size:frame.size))
        view.image = NSImage(cgImage:image,size:frame.size)
        view.imageScaling = .scaleAxesIndependently
        view.toolTip = "拖移贴图，双击关闭"
        view.dismiss = { [weak self, weak panel] in panel?.close(); self?.pins.removeAll { $0 === panel } }
        panel.contentView = view
        panel.orderFrontRegardless()
        pins.append(panel)
    }

    @objc private func closePins() {pins.forEach { $0.close() };pins.removeAll()}

    private var stamp: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from:Date())
    }

    private func record(screen: NSScreen, rect: NSRect) {
        guard !busy, recorder == nil, rect.width >= 2, rect.height >= 2 else {return}
        let device = InlineRecorder()
        let url: URL
        do { url = try RecordingCopy.output(stamp:stamp) }
        catch { notify("无法创建录屏缓存",screen:screen,warning:true); return }
        videoFile = url
        recorder = device
        busy = true
        clearSelection()
        let panel = NSPanel(contentRect:NSRect(origin:.zero,size:NSSize(width:146,height:38)),styleMask:[.nonactivatingPanel,.borderless],backing:.buffered,defer:false)
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        let button = NSButton(title:"正在准备…",target:self,action:#selector(stop))
        button.bezelStyle = .rounded
        button.isEnabled = false
        panel.contentView = button
        let area = rect.offsetBy(dx:screen.frame.minX,dy:screen.frame.minY)
        let position = CaptureChromeLayout.chromePlacement(selection:area,visibleFrame:screen.visibleFrame,chromeSize:panel.frame.size)
        panel.setFrameOrigin(position.frame.origin)
        panel.orderFrontRegardless()
        stopPanel = panel
        device.onFailure = { [weak self] error in self?.finished(error) }
        Task {
            do {
                try await Task.sleep(for:.milliseconds(140))
                try await device.start(screen:screen,selection:rect,destination:url)
                guard self.recorder === device else { return }
                busy = false
                button.title = "🔴 停止并复制"
                button.isEnabled = true
                item.button?.image = nil
                item.button?.title = "🔴 停止并复制"
                item.button?.toolTip = "停止录制并选择复制 MP4 或 GIF"
                if exitAfterStop { stop() }
            } catch { finished(error) }
        }
    }

    @objc private func stop() {
        guard let recorder, !busy else { return }
        busy = true
        (stopPanel?.contentView as? NSButton)?.isEnabled = false
        (stopPanel?.contentView as? NSButton)?.title = "正在结束…"
        Task {
            do {try await recorder.stop(); finished(nil)}
            catch {finished(error)}
        }
    }

    private func finished(_ error: Error?) {
        guard recorder != nil else { return }
        let anchor = stopPanel.map { NSPoint(x:$0.frame.minX,y:$0.frame.maxY) } ?? NSEvent.mouseLocation
        let file = videoFile
        stopPanel?.close()
        stopPanel = nil
        videoFile = nil
        recorder = nil
        busy = false
        resetItem()
        if let file { RecordingCopy.remember(file) }
        if let error {message("录制未完成",error.localizedDescription)}
        else if let file, !exitAfterStop { offerClip(file,at:anchor) }
        if exitAfterStop { NSApp.reply(toApplicationShouldTerminate:true) }
    }

    @objc private func recopy() {
        guard let last = RecordingCopy.last else { return }
        offerClip(last,at:NSEvent.mouseLocation)
    }

    private func offerClip(_ file: URL, at anchor:NSPoint) {
        guard RecordingCopy.isFile(file) else {notify("无法读取录屏",warning:true);return}
        choosingClip = file
        // Run after the initiating button or status-menu action has unwound.
        DispatchQueue.main.async { [weak self] in
            guard let self, choosingClip == file else {return}
            defer { choosingClip = nil }
            let menu = RecordingCopy.choices(target:self,action:#selector(chooseFormat(_:)))
            menu.popUp(positioning:nil,at:anchor,in:nil)
        }
    }

    @objc private func chooseFormat(_ sender:NSMenuItem) {
        guard let file = choosingClip ?? RecordingCopy.last, let choice = sender.representedObject as? String,
              let format = RecordingCopy.Format(rawValue:choice), !convertingClip else {return}
        convertingClip = true
        if format == .gif {
            item.button?.image = nil
            item.button?.title = "正在转换 GIF…"
        }
        Task {
            defer { convertingClip = false; resetItem() }
            do {
                try await RecordingCopy.copy(format,source:file,to:.general)
                notify("已复制 " + format.rawValue)
            } catch {
                let alert = NSAlert()
                alert.messageText = "未能复制 " + format.rawValue
                alert.informativeText = error.localizedDescription
                alert.addButton(withTitle:"重新选择")
                alert.addButton(withTitle:"稍后再试")
                if alert.runModal() == .alertFirstButtonReturn {
                    offerClip(file,at:NSEvent.mouseLocation)
                }
            }
        }
    }

}

private final class PinImageView: NSImageView {
    var dismiss: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, frame.contains(point) else { return nil }
        return self
    }
    override var mouseDownCanMoveWindow: Bool {true}
    override func mouseDown(with event: NSEvent) {
        if event.clickCount > 1 { dismiss?() } else { window?.performDrag(with:event) }
    }
    override func rightMouseDown(with event: NSEvent) { dismiss?() }
}
