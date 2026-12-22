import AppKit
import SwiftUI
import CaptureKit
import AnnotationKit
import SharedKit

@MainActor
enum InlineChecks {
    static func copy(_ image: CGImage, to board: NSPasteboard) -> Bool {
        guard let png = NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:]) else {return false}
        let object = NSPasteboardItem()
        object.setData(png, forType:.png)
        if let tiff = NSBitmapImageRep(cgImage:image).tiffRepresentation {object.setData(tiff,forType:.tiff)}
        board.clearContents()
        return board.writeObjects([object])
    }

    static func sample(size:CGSize,scale:CGFloat) -> CGImage? {
        let width = Int(size.width * scale), height = Int(size.height * scale)
        guard let cg = CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else {return nil}
        cg.scaleBy(x:scale,y:scale)
        NSGraphicsContext.saveGraphicsState()
        defer {NSGraphicsContext.restoreGraphicsState()}
        NSGraphicsContext.current = NSGraphicsContext(cgContext:cg,flipped:false)
        NSColor(white:0.92,alpha:1).setFill()
        NSRect(origin:.zero,size:size).fill()
        let x = size.width/2-360, y = size.height/2-158
        NSColor.white.setFill()
        NSRect(x:x,y:y,width:720,height:316).fill()
        func label(_ t:String,_ dx:CGFloat,_ dy:CGFloat,_ pt:CGFloat,_ weight:NSFont.Weight = .regular,_ shade:CGFloat = 0.12) {
            (t as NSString).draw(at:NSPoint(x:x+dx,y:y+dy),withAttributes:[.font:NSFont.systemFont(ofSize:pt,weight:weight),.foregroundColor:NSColor(white:shade,alpha:1)])
        }
        label("工具调用耗时",32,243,24,.semibold)
        label("示例  /  三个独立任务，耗时分别为 2 秒，3 秒和 5 秒",32,211,15,.regular,0.36)
        label("串行",32,148,19,.medium)
        label("并行",32,78,19,.medium)
        for (index, len) in [10,5].enumerated() {
            let yy = CGFloat(index == 0 ? 147 : 77)
            NSColor(calibratedRed:0.12,green:0.20,blue:0.31,alpha:1).setFill()
            NSBezierPath(roundedRect:NSRect(x:x+110,y:y+yy,width:CGFloat(len)*42,height:31),xRadius:5,yRadius:5).fill()
            label("\(len) s",565,yy+1,19,.semibold)
        }
        return cg.makeImage()
    }

    static func run(directory:URL) {
        func check(_ value:Bool,_ what:String) {
            if !value { fatalError("FAILED "+what) }
            print("PASS "+what)
        }
        try! FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        check(Profile.bundled.keyCode == 0 && Profile.bundled.recordingFPS == 30, "bundled ⌘⇧A and 30 fps")
        UserDefaults.standard.register(defaults:Profile.bundled.preferences)
        let source = sample(size:CGSize(width:720,height:316),scale:2)!
        let session = AllInOneAnnotationSession(sourceImage:source,displayScale:0.5)
        check(session.currentTool == .spotlight,"opens on Spotlight")
        let state = CaptureAllInOneChromeState(presets:[.freeform],activePreset:.freeform,visibleToolCount:7)
        let chrome = CaptureAllInOneChromeView(state:state,session:session,onAction:{_ in},onPresetSelected:{_ in})
        let renderer = ImageRenderer(content:chrome)
        renderer.scale = 2
        let strip = renderer.cgImage!
        check(strip.width == 1306 && strip.height == 80,"single bar at 2x")
        func save(_ image:CGImage,_ name:String) {
            let png = NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])!
            try! png.write(to:directory.appendingPathComponent(name))
        }
        save(strip,"Toolbar.png")
        let rect = CGRect(x:40,y:375,width:1240,height:146)
        session.document.addObject(SpotlightObject(rect:rect))
        let image = session.renderedOutputImage(for:.copy)!
        check(image.width == 1440 && image.height == 632,"no decorative margins")
        save(image,"Spotlight.png")
        let pb = NSPasteboard.withUniqueName()
        defer {pb.releaseGlobally()}
        check(copy(image,to:pb) && pb.data(forType:.png) != nil && pb.data(forType:.tiff) != nil,"private clipboard PNG and TIFF")
        session.document.undo()
        check(session.document.objects.isEmpty,"undo")
        for key in ["r","a","d","p","t","c","g","h"] { check(AnnotationToolShortcut.tool(for:key) != nil, "shortcut "+key) }
        // In-memory AppKit events stay inside our own off-screen fixture.
        let canvas = AnnotationCanvasNSView(frame:NSRect(x:0,y:0,width:720,height:316))
        canvas.document = session.document
        canvas.sourceImage = source
        canvas.zoomScale = 0.5
        canvas.currentTool = .spotlight
        let holder = NSWindow(contentRect:canvas.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        holder.isReleasedWhenClosed = false
        holder.contentView = canvas
        func event(_ type:NSEvent.EventType,_ view:NSView,_ x:CGFloat,_ y:CGFloat) -> NSEvent {
            let loc = view.convert(CGPoint(x:x,y:y), to:nil)
            return NSEvent.mouseEvent(with:type,location:loc,modifierFlags:[],timestamp:0,windowNumber:holder.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
        }
        canvas.mouseDown(with:event(.leftMouseDown,canvas,47,53))
        canvas.mouseDragged(with:event(.leftMouseDragged,canvas,307,178))
        canvas.mouseUp(with:event(.leftMouseUp,canvas,307,178))
        check(session.document.objects.count == 1 && session.document.objects.first?.bounds == CGRect(x:94,y:106,width:520,height:250),"drag creates Spotlight in pixel coordinates")
        let frame = session.renderedOutputImage(for:.copy)!
        let base = NSBitmapImageRep(cgImage:source)
        let drawn = NSBitmapImageRep(cgImage:frame)
        func light(_ img:NSBitmapImageRep, _ x:Int,_ y:Int) -> CGFloat { img.colorAt(x:x,y:y)!.usingColorSpace(.deviceRGB)!.redComponent }
        check(abs(light(base,300,190) - light(drawn,300,190)) < 0.02 && light(drawn,1200,190) < light(base,1200,190) - 0.25,"inside preserved and outside dimmed")
        let selector = RegionSelection(frame:canvas.bounds,image:source)
        holder.contentView = selector
        var area = CGRect.zero
        selector.onSelection = {area = $0}
        selector.mouseDown(with:event(.leftMouseDown,selector,475,299))
        selector.mouseDragged(with:event(.leftMouseDragged,selector,20,20))
        selector.mouseUp(with:event(.leftMouseUp,selector,20,20))
        check(area == CGRect(x:20,y:20,width:455,height:279),"reverse drag selects region")
        var cancelled = false
        selector.onCancel = { cancelled = true }
        selector.cancelOperation(nil)
        check(cancelled,"cancel callback")
        holder.close()
        let crop = CaptureDisplayGeometry.frozenImageCropRect(screenLocalRect:area,screenSize:CGSize(width:720,height:316),imageSize:CGSize(width:1440,height:632))
        let film = try! InlineRecorder.geometry(screenSize:CGSize(width:720,height:316),selection:area,scale:2)
        check(crop == film.source.applying(CGAffineTransform(scaleX:2,y:2)) && Int(crop.width)==film.width && Int(crop.height)==film.height, "record and annotate identical crop")
        let originalPen = session.currentColor
        session.currentTool = .highlighter
        check(session.currentStyle.color == .yellow && session.currentStyle.opacity == 0.35, "independent translucent yellow highlighter")
        session.currentTool = .arrow
        check(session.currentStyle.color == originalPen && session.currentStyle.opacity == 1, "normal tool color unchanged")
        let rectVideo = try! InlineRecorder.geometry(screenSize:CGSize(width:1512,height:982),selection:CGRect(x:20,y:60,width:455,height:279),scale:2)
        check(rectVideo.source == CGRect(x:20,y:643,width:455,height:279) && rectVideo.width == 910 && rectVideo.height == 558,"same recording region, 910x558")
    }
}
