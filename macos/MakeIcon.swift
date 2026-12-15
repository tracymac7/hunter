import AppKit
import Foundation
try FileManager.default.createDirectory(atPath:"Frame.iconset",withIntermediateDirectories:true)
for sz in [16,32,128,256,512] {
    for scale in [1,2] {
        let px=sz*scale
        let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:px,pixelsHigh:px,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        let context=NSGraphicsContext(bitmapImageRep:rep)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current=context
        let c=context.cgContext
        c.scaleBy(x:CGFloat(px)/1024,y:CGFloat(px)/1024)
        let box=NSBezierPath(roundedRect:NSRect(x:88,y:88,width:848,height:848),xRadius:196,yRadius:196)
        NSGradient(starting:NSColor(srgbRed:0.04,green:0.46,blue:0.38,alpha:1),ending:NSColor(srgbRed:0.02,green:0.22,blue:0.23,alpha:1))!.draw(in:box,angle:270)
        NSColor.white.setStroke()
        for x in [337,687] {
            let circle=NSBezierPath(ovalIn:NSRect(x:x-133,y:363,width:266,height:266));circle.lineWidth=48;circle.stroke()
        }
        let bridge=NSBezierPath();bridge.move(to:NSPoint(x:467,y:525))
        bridge.curve(to:NSPoint(x:557,y:525),controlPoint1:NSPoint(x:495,y:545),controlPoint2:NSPoint(x:529,y:545));bridge.lineWidth=42;bridge.stroke()
        let gold=NSColor(srgbRed:1,green:0.81,blue:0.51,alpha:1)
        gold.setFill();NSBezierPath(ovalIn:NSRect(x:625,y:469,width:53,height:53)).fill();NSBezierPath(ovalIn:NSRect(x:697,y:469,width:53,height:53)).fill()
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"Frame.iconset/icon_"+String(sz)+"x"+String(sz)+(scale==1 ? "" : "@2x")+".png"))
    }
}
