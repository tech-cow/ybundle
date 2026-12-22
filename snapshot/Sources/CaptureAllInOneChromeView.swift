import AnnotationKit
import AppKit
import CaptureKit
import Observation
import SharedKit
import SwiftUI

enum CaptureAllInOneAction {
    case area, fullscreen, window, scrolling, timer, recording
    case ocr, pin, save, copy, cancel
}

@MainActor
@Observable
final class CaptureAllInOneChromeState {
    let presets: [CapturePreset]
    var activePreset: CapturePreset
    var optionsRowAboveMainBar = false
    let visibleToolCount: Int

    init(presets: [CapturePreset], activePreset: CapturePreset, visibleToolCount: Int) {
        self.presets = presets
        self.activePreset = activePreset
        self.visibleToolCount = visibleToolCount
    }
}

/// Keep the original panel interface so the coordinator owns capture and export.
struct CaptureAllInOneChromeView: View {
    let state: CaptureAllInOneChromeState
    let session: AllInOneAnnotationSession?
    let onAction: (CaptureAllInOneAction) -> Void
    let onPresetSelected: (CapturePreset) -> Void

    var body: some View {
        HStack(spacing: 0) {
            InlineButton("滚动长截图", .scroll) { onAction(.scrolling) }
            InlineButton("识别并复制选区文字 (OCR)", .ocr) { onAction(.ocr) }
            if let session {
                InlineAnnotationTools(session: session)
                InlineSeparator()
            }
            InlineButton("贴到桌面 (⌘P)，可拖动，双击关闭", .pin) { onAction(.pin) }
            InlineButton("无声录制选区，停止后选择 MP4 或 GIF", .record) { onAction(.recording) }
            InlineButton("保存 (⌘S)", .save) { onAction(.save) }
            InlineButton("复制并退出 (↩)", .copy) { onAction(.copy) }
        }
        .padding(.horizontal, 10)
        .frame(width: 653, height: 40)
        .background(LinearGradient(colors: [.white, Color(white: 0.955)], startPoint: .top, endPoint: .bottom))
        .environment(\.appearsActive, true)
        .environment(\.colorScheme, .light)
    }
}

private struct InlineSeparator: View {
    var body: some View {
        Rectangle().fill(Color.black.opacity(0.19))
            .frame(width: 1, height: 14)
            .frame(width: 11)
    }
}

private struct InlineAnnotationTools: View {
    @ObservedObject var session: AllInOneAnnotationSession
    private static let palette: [(AnnotationColor, String)] = [
        (.red, "红色"), (.orange, "橙色"), (.yellow, "黄色"), (.green, "绿色"),
        (.blue, "蓝色"), (.purple, "紫色"), (.white, "白色"), (.black, "黑色")
    ]

    var body: some View {
        HStack(spacing: 0) {
            InlineButton("荧光笔 (H)", .highlighter, active: session.currentTool == .highlighter) {
                session.switchTool(.highlighter)
            }
            InlineSeparator()
            tool(.rectangle, "矩形", .rectangle)
            tool(.arrow, "箭头", .arrow)
            tool(.freehand, "画笔", .pencil)
            tool(.pixelate, "马赛克", .mosaic)
            tool(.text, "文字", .text)
            tool(.counter, "步骤", .step)
            tool(.spotlight, "聚光灯", .spotlight)
            InlineSeparator()
            InlineButton("撤销 (⌘Z)", .undo) {
                session.document.undo()
                session.markChanged()
            }
            .disabled(!session.document.canUndo)
        }
        .annotationToolShortcuts(
            currentTool: Binding(get: { session.currentTool }, set: { session.switchTool($0) }),
            isEnabled: !session.isEditingText
        )
    }

    private func tool(_ kind: AnnotationTool, _ title: String, _ icon: ToolbarGlyph) -> some View {
        let hint = AnnotationToolShortcut.helpTitle(title, for: kind)
        return InlineButton(hint, icon, active: session.currentTool == kind) {
            session.switchTool(kind)
        }
        .contextMenu {
            if kind != .spotlight {
                if kind != .pixelate {
                    Menu("颜色") {
                        ForEach(Self.palette, id: \.0) { color, label in
                            Button {
                                if session.currentTool != kind { session.switchTool(kind) }
                                session.currentColor = color
                                UserDefaults.standard.set(color.rawValue, forKey: "annotationLastColor")
                                session.updateSelectedStyle()
                            } label: {
                                Label(label, systemImage: session.currentColor == color ? "checkmark.circle.fill" : "circle.fill")
                                    .foregroundStyle(Color(cgColor: color.cgColor))
                            }
                        }
                    }
                }
                let sizes = sizePresets(for: kind)
                Menu(sizes.title) {
                    ForEach(sizes.values, id: \.self) { size in
                        Button("\(size) pt") {
                            if session.currentTool != kind { session.switchTool(kind) }
                            session.setSliderValue(CGFloat(size))
                        }
                    }
                }
            }
        }
    }

    private func sizePresets(for tool: AnnotationTool) -> (title: String, values: [Int]) {
        switch tool {
        case .text: ("字号", [14, 18, 24, 32, 48, 64])
        case .pixelate: ("马赛克大小", [6, 12, 18, 24, 32])
        case .counter: ("圆点半径", [12, 16, 20, 24, 32])
        default: ("线宽", [1, 2, 3, 5, 8, 12])
        }
    }
}

/// A chisel tip and a yellow stroke distinguish this tool from the freehand pencil.
private struct HighlighterGlyph: View {
    let ink: Color

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 1)
                .fill(Color(red: 1, green: 0.83, blue: 0.07))
                .frame(width: 21, height: 3.5)
                .offset(y: 8.5)
            Path { p in
                p.move(to: CGPoint(x: 6, y: 12))
                p.addLine(to: CGPoint(x: 16, y: 2))
                p.addLine(to: CGPoint(x: 21, y: 7))
                p.addLine(to: CGPoint(x: 11, y: 17))
                p.closeSubpath()
                p.move(to: CGPoint(x: 8.5, y: 9.5))
                p.addLine(to: CGPoint(x: 13.5, y: 14.5))
            }
            .stroke(ink, style: SwiftUI.StrokeStyle(lineWidth: 1.65, lineJoin: .round))
            Path { p in
                p.move(to: CGPoint(x: 7, y: 12.5))
                p.addLine(to: CGPoint(x: 2, y: 17.5))
                p.addLine(to: CGPoint(x: 7, y: 17.5))
                p.addLine(to: CGPoint(x: 9.5, y: 15))
                p.closeSubpath()
            }
            .fill(ink)
        }
        .frame(width: 23, height: 24)
    }
}

/// All shapes use a 24-point canvas. The button supplies the larger hit target.
private enum ToolbarGlyph {
    case scroll, ocr, highlighter, rectangle, arrow, pencil, mosaic, text
    case step, spotlight, undo, pin, record, save, copy

    @ViewBuilder
    func view(active: Bool) -> some View {
        let ink = active ? Color(red: 0, green: 0.616, blue: 1) : Color(white: 0.298)
        let red = Color(red: 0.90, green: 0.12, blue: 0.14)
        switch self {
        case .scroll:
            ZStack {
                RoundedRectangle(cornerRadius: 2.5)
                    .strokeBorder(ink, lineWidth: 1.6)
                    .frame(width: 17, height: 22)
                Image(systemName: "arrow.up.and.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(ink)
            }
        case .ocr:
            Image(systemName: "text.viewfinder").font(.system(size: 19)).foregroundStyle(ink)
        case .highlighter:
            HighlighterGlyph(ink: ink)
        case .rectangle:
            RoundedRectangle(cornerRadius: 2)
                .strokeBorder(ink, lineWidth: 2)
                .frame(width: 20, height: 19)
        case .arrow:
            Path { path in
                path.move(to: CGPoint(x: 2, y: 22))
                path.addLine(to: CGPoint(x: 12, y: 9))
                path.addLine(to: CGPoint(x: 8, y: 7))
                path.addLine(to: CGPoint(x: 22, y: 2))
                path.addLine(to: CGPoint(x: 17, y: 16))
                path.addLine(to: CGPoint(x: 15, y: 12))
                path.closeSubpath()
            }
            .fill(ink)
            .frame(width: 24, height: 24)
        case .pencil:
            Image(systemName: "pencil.and.scribble")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(ink)
        case .mosaic:
            Canvas { context, _ in
                let tones: [Double] = [1, 0.4, 0.8, 0.32, 0.6, 0.9, 0.25, 1,
                                       0.33, 0.65, 1, 0.48, 1, 0.26, 0.56, 0.9]
                for (index, tone) in tones.enumerated() {
                    let rect = CGRect(x: (index % 4) * 5, y: (index / 4) * 5, width: 5, height: 5)
                    context.fill(Path(rect), with: .color(ink.opacity(tone)))
                }
            }
            .frame(width: 20, height: 20)
        case .text:
            Text("T").font(.system(size: 23, weight: .semibold, design: .serif)).foregroundStyle(ink)
        case .step:
            Text("1").font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(Circle().fill(red))
        case .spotlight:
            // An even-odd fill makes the inner window transparent on any background.
            let outer = RoundedRectangle(cornerRadius: 2.5)
            ZStack {
                Path { path in
                    path.addRoundedRect(in: CGRect(x: 0, y: 0, width: 22, height: 20),
                                        cornerSize: CGSize(width: 2.5, height: 2.5))
                    path.addRoundedRect(in: CGRect(x: 5, y: 5, width: 12, height: 10),
                                        cornerSize: CGSize(width: 1, height: 1))
                }
                .fill(ink.opacity(0.55), style: FillStyle(eoFill: true))
                outer.strokeBorder(ink, lineWidth: 1.5)
                RoundedRectangle(cornerRadius: 1.5).stroke(ink, lineWidth: 1.3)
                    .frame(width: 12, height: 10)
            }
            .frame(width: 22, height: 20)
        case .undo:
            Image(systemName: "arrow.uturn.backward")
                .font(.system(size: 18, weight: .medium)).foregroundStyle(ink)
        case .pin:
            Image(systemName: "pin.fill")
                .font(.system(size: 19)).foregroundStyle(Color(white: 0.12))
                .rotationEffect(.degrees(38))
        case .record:
            Image(systemName: "record.circle")
                .font(.system(size: 19, weight: .medium)).foregroundStyle(red)
        case .save:
            Image(systemName: "square.and.arrow.down")
                .font(.system(size: 18, weight: .medium)).foregroundStyle(ink)
        case .copy:
            Image(systemName: "doc.on.doc")
                .font(.system(size: 18, weight: .medium)).foregroundStyle(ink)
        }
    }
}

private struct InlineButton: View {
    let title: String
    let icon: ToolbarGlyph
    let active: Bool
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    init(_ title: String, _ icon: ToolbarGlyph, active: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.active = active
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            icon.view(active: active)
            .frame(width: 40, height: 24)
            .background {
                RoundedRectangle(cornerRadius: 5)
                    .fill(active ? Color.blue.opacity(0.14) : Color.black.opacity(hovered && enabled ? 0.065 : 0))
                    .frame(width: 34, height: 28)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovered = $0 }
        .help(Text(verbatim: title))
        .accessibilityLabel(Text(verbatim: title))
    }
}
