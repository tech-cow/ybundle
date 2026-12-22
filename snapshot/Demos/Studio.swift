// Rebuild README media without supplying any screen, clipboard or user file.
// Only a fixed synthetic window is eligible for the recorder.
import AnnotationKit
import AppKit
import CaptureKit
import SwiftUI
@preconcurrency import ScreenCaptureKit

private let sceneSize = CGSize(width: 896, height: 460)
private let paper = CGSize(width: 784, height: 316)

private struct Workload: View {
    let navy = Color(red:0.09,green:0.16,blue:0.27)
    let colors = [Color(red:0.24,green:0.39,blue:0.78), Color(red:0.11,green:0.55,blue:0.58), Color(red:0.42,green:0.34,blue:0.78)]
    private func label(_ text:String, _ x:CGFloat, _ y:CGFloat, _ size:CGFloat, _ weight:Font.Weight = .regular) -> some View {
        Text(text).font(.system(size:size,weight:weight)).foregroundStyle(navy).fixedSize().offset(x:x,y:y)
    }
    private func bar(_ i:Int, _ x:CGFloat, _ y:CGFloat) -> some View {
        let seconds = [2,3,5][i]
        return Text("\(seconds) s").font(.system(size:15,weight:.semibold,design:.rounded))
            .foregroundStyle(.white)
            .frame(width:CGFloat(seconds)*46-3,height:30)
            .background(colors[i],in:RoundedRectangle(cornerRadius:5))
            .offset(x:x,y:y)
    }
    var body: some View {
        ZStack(alignment:.topLeading) {
            Color.white
            label("三个独立的工具调用",36,26,24,.semibold)
            label("任务耗时分别为 2 秒，3 秒和 5 秒",36,64,16)
            label("串行",37,119,18,.medium)
            bar(0,131,116)
            bar(1,223,116)
            bar(2,361,116)
            label("10 s",660,115,23,.semibold)
            Rectangle().fill(navy.opacity(0.12)).frame(width:710,height:1).offset(x:36,y:166)
            label("并行",37,219,18,.medium)
            bar(0,131,181)
            bar(1,131,217)
            bar(2,131,253)
            label("5 s",660,216,23,.semibold)
        }.frame(width:paper.width,height:paper.height).environment(\.colorScheme,.light)
    }
}

private struct Stage: View {
    let content:CGImage
    let strip:CGImage
    let cursor:CGPoint?
    var body: some View {
        ZStack(alignment:.topLeading) {
            LinearGradient(colors:[Color(red:0.83,green:0.89,blue:0.98),Color(red:0.69,green:0.76,blue:0.90)],
                           startPoint:.topLeading,endPoint:.bottomTrailing)
            Image(decorative:content,scale:2).frame(width:paper.width,height:paper.height)
                .overlay(Rectangle().stroke(Color.white,lineWidth:1.5))
                .overlay {
                    ForEach(0..<4) { i in
                        Circle().fill(.white).overlay(Circle().stroke(Color.black.opacity(0.35),lineWidth:0.8))
                            .frame(width:7,height:7)
                            .position(x:i%2 == 0 ? 0 : paper.width,y:i<2 ? 0 : paper.height)
                    }
                }
                .shadow(color:Color.black.opacity(0.12),radius:14,y:6)
                .offset(x:56,y:39)
            Image(decorative:strip,scale:2)
                .clipShape(RoundedRectangle(cornerRadius:7))
                .shadow(color:Color.black.opacity(0.23),radius:8,y:5)
                .offset(x:121.5,y:370)
            if let cursor {
                Image(systemName:"cursorarrow").font(.system(size:23))
                    .foregroundStyle(.black).shadow(color:.white,radius:1)
                    .offset(x:cursor.x,y:cursor.y)
            }
        }.frame(width:sceneSize.width,height:sceneSize.height)
    }
}

@MainActor
private final class Demo {
    let source:CGImage
    var strips:[AnnotationTool:CGImage] = [:]
    init() {
        let r = ImageRenderer(content:Workload())
        r.scale = 2
        source = r.cgImage!
        let session = AllInOneAnnotationSession(sourceImage:source,displayScale:0.5)
        let state = CaptureAllInOneChromeState(presets:[.freeform],activePreset:.freeform,visibleToolCount:10)
        for kind in [AnnotationTool.spotlight,.highlighter,.arrow,.counter] {
            session.currentTool = kind
            if session.document.objects.isEmpty {
                session.document.addObject(FreehandObject())
            }
            let bar = CaptureAllInOneChromeView(state:state,session:session,onAction:{_ in},onPresetSelected:{_ in})
            let render = ImageRenderer(content:bar)
            render.scale = 2
            strips[kind] = render.cgImage!
        }
    }

    func frame(_ scene: Int,_ time:Double, still:Bool = false) -> CGImage {
        func ease(_ start:Double,_ end:Double) -> CGFloat {
            let t = min(1,max(0,(time-start)/(end-start)))
            return t*t*(3-2*t)
        }
        func point(_ x:CGFloat,_ y:CGFloat) -> CGPoint {CGPoint(x:56+x,y:39+y)}
        var tool:AnnotationTool = .spotlight
        var objects:[any AnnotationObject] = []
        var pointer:CGPoint?
        let red = AnnotationKit.StrokeStyle(color:AnnotationColor(rawValue:"#DB000E")!,lineWidth:6,arrowHead:.filled)
        if scene == 0 {
            let t = ease(0.55,2.25)
            if t > 0 {
                objects.append(SpotlightObject(rect:CGRect(x:38,y:344,width:1484*t,height:246*t)))
            }
            pointer = point(19+742*t,172+123*t)
            if time > 2.85 { pointer = nil }
        } else {
            let t = ease(0.4,1.4)
            tool = .highlighter
            pointer = point(39+235*t,76)
            if t>0 {
                let points = [CGPoint(x:78,y:151),CGPoint(x:78+470*t,y:151)]
                objects.append(FreehandObject(points:points,style:AnnotationKit.StrokeStyle(color:.yellow,lineWidth:39,opacity:0.35)))
            }
            if time > 1.58 {
                tool = .arrow
                let s = ease(1.7,2.5)
                pointer = point(534+110*s,267-32*s)
                if s>0 {
                    objects.append(ArrowObject(start:CGPoint(x:1068,y:534),end:CGPoint(x:1068+220*s,y:534-64*s),style:red))
                }
            }
            if time>2.8 {
                tool = .counter
                pointer = nil
                objects.append(CounterObject(center:CGPoint(x:197,y:265),number:1,radius:23,style:red))
                if time>3.25 { objects.append(CounterObject(center:CGPoint(x:197,y:464),number:2,radius:23,style:red)) }
            }
        }
        let result = AnnotationRenderer.render(sourceImage:source,objects:objects)!
        let stage = Stage(content:result,strip:strips[tool]!,cursor:still ? nil : pointer)
        let r = ImageRenderer(content:stage)
        r.scale = still ? 2 : 1
        return r.cgImage!
    }
}

@main @MainActor
struct Studio {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task {
            do { try await run(); exit(0) } catch {print(error);exit(1)}
        }
        app.run()
    }

    static func run() async throws {
        let folder = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        func save(_ file:String,_ image:CGImage) throws {
            let png = NSBitmapImageRep(cgImage:image).representation(using:.png, properties:[:])!
            try png.write(to:folder.appendingPathComponent(file))
        }
        let demo = Demo()
        try save("toolbar.png",demo.strips[.spotlight]!)
        try save("focus.png",demo.frame(0,4,still:true))
        try save("markup.png",demo.frame(1,4,still:true))
        if CommandLine.arguments.contains("--stills") { return }
        guard CGPreflightScreenCaptureAccess(), let display = NSScreen.screens.first else {exit(77)}
        let frame = NSRect(origin:CGPoint(x:display.frame.midX-448,y:display.frame.midY-230),size:sceneSize)
        let panel = NSPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isOpaque = true
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        let background = Int(CGWindowLevelForKey(.desktopWindow))
        panel.level = NSWindow.Level(rawValue:background-1)
        guard panel.level.rawValue < background else {exit(77)}
        let surface = NSView(frame:NSRect(origin:.zero,size:sceneSize))
        surface.wantsLayer = true
        panel.contentView = surface
        panel.orderFrontRegardless()
        defer {panel.orderOut(nil);panel.close()}
        func paint(_ scene:Int,_ t:Double) {
            autoreleasepool {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                surface.layer?.contents = demo.frame(scene,t)
                CATransaction.commit()
                panel.display()
            }
        }
        paint(0,0)
        try await Task.sleep(for:.milliseconds(200))
        let process = try await SCShareableContent.currentProcess
        guard let window = process.windows.first(where:{
            $0.owningApplication?.processID == getpid() && Int($0.windowID) == panel.windowNumber
        }) else {exit(77)}
        for (scene,name) in ["focus","markup"].enumerated() {
            let recorder = InlineRecorder()
            let output = folder.appendingPathComponent(name+".mp4")
            paint(scene,0)
            // Start with a fresh frame even when the cursor is stationary.
            let task = Task { @MainActor in
                for i in 0..<(scene == 0 ? 53 : 63) {
                    paint(scene, Double(i)/12)
                    try await Task.sleep(for:.milliseconds(76))
                }
            }
            defer {task.cancel()}
            try await recorder.startSynthetic(window:window,destination:output)
            try await task.value
            try await recorder.stop()
            print("Recorded", name)
        }
    }
}
