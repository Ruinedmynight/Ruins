import AppKit
import AVFoundation

// Offline illustrations and motion studies, drawn in a 960 x 540 coordinate space.
let root = URL(fileURLWithPath: CommandLine.arguments[1])
let palettes = [
    [0x17234b,0xef7670,0xffca86,0xffefb0,0x965273,0x513960,0x251f45,0x101629],
    [0x031729,0x137584,0x99efd2,0xe2fff0,0x408b91,0x23526c,0x14354d,0x07182b],
    [0x21144b,0x8658be,0xff94ac,0xffdfdf,0x935999,0x633a83,0x362361,0x110e30]
]
func draw(_ c: CGContext, _ scene: Int, _ t: Double) {
    let colors = palettes[scene].map { n in
        CGColor(red: Double(n >> 16)/255, green: Double((n >> 8)&255)/255, blue: Double(n&255)/255, alpha: 1)
    }
    func color(_ i:Int, _ a:Double = 1) { c.setFillColor(colors[i].copy(alpha: a)!) }
    func disk(_ x:Double,_ y:Double,_ r:Double) { c.fillEllipse(in:CGRect(x:x-r,y:y-r,width:r*2,height:r*2)) }
    func grad(_ a:Double,_ b:Double,_ ids:[Int]) {
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: ids.map{colors[$0]} as CFArray, locations:nil)!
        c.drawLinearGradient(g,start:CGPoint(x:0,y:a),end:CGPoint(x:0,y:b),options:[])
    }
    func path(_ p:[(Double,Double)]) {
        c.beginPath()
        for (i,v) in p.enumerated() {
            if i == 0 { c.move(to:CGPoint(x:v.0,y:v.1)) }
            else { c.addLine(to:CGPoint(x:v.0,y:v.1)) }
        }
        c.closePath(); c.fillPath()
    }
    func rand(_ i:Int)->Double { let v = sin(Double(i)*78.233)*43758.54; return v-floor(v) }
    grad(540,180,[0,1,2]);grad(180,0,[2,5,7])
    for i in 1...170 {
        color(3,0.4+0.32*sin(t*2+Double(i)))
        disk(rand(i)*960,320+rand(i+10)*220,0.3+rand(i+41))
    }
    let x = 490.0+35*sin(t*0.14)
    let y = 299.0+26*cos(t*0.23)
    for i in 1...16 { color(3,0.021);disk(x,y,80+Double(i)*6) }
    color(3);disk(x,y,80)
    if scene == 2 {
        c.saveGState();c.translateBy(x:x,y:y);c.rotate(by:0.28)
        c.setStrokeColor(colors[3]);c.setLineWidth(3)
        c.strokeEllipse(in:CGRect(x:-146,y:-16,width:292,height:32));c.restoreGState()
    }
    for layer in 0...2 {
        var p:[(Double,Double)] = [(0,180)]
        for i in 0...160 {
            let u = Double(i)*6
            let z = u+Double(layer*135)+t*Double(layer+1)*3
            let h = 228-Double(layer)*19+sin(z/84)*24+sin(z/29)*11+sin(z/8)*3
            p.append((u,h+abs(u-480)*0.16))
        }
        p.append((960,180));color(4+layer);path(p)
    }
    for i in 0..<430 {
        let d = rand(i+81)*180
        let u = rand(i+304)*960+sin(t*1.6+Double(i))*12
        color(abs(x-u)<18+d*0.52 ? 3 : 6,0.16+rand(i+99)*0.42)
        c.fill(CGRect(x:u,y:180-d,width:6+rand(i)*38,height:0.5+d/140))
    }
    if scene == 0 {
        let u = 338+14*t, v = 124+sin(t*2)*2
        color(7);path([(u-35,v),(u+34,v),(u+21,v-10),(u-20,v-10)])
        color(3);path([(u,v+6),(u,v+76),(u-28,v+6)])
        color(7);path([(u+3,v+6),(u+3,v+65),(u+28,v+6)])
    } else if scene == 1 {
        color(7);path([(525,138),(595,165),(639,164),(702,138)])
        color(3);path([(592,161),(605,244),(621,244),(633,161)])
        color(7);c.fill(CGRect(x:598,y:242,width:31,height:20))
        color(3);c.fill(CGRect(x:602,y:246,width:23,height:13))
        color(3,0.23);path([(610,251),(110,245+sin(t)*105),(110,316+sin(t)*105)])
    } else {
        for i in 0..<6 {
            let u = 960 * (1-((rand(i)+t*0.12).truncatingRemainder(dividingBy:1)))
            let v = 280+rand(i+88)*170
            color(3,0.7);path([(u,v),(u+89,v+43),(u+2,v+3)])
        }
    }
    for side in 0...1 {
        c.saveGState()
        if side == 1 { c.translateBy(x:960,y:0);c.scaleBy(x:-1,y:1) }
        color(7);path([(0,190),(195,77),(410,0),(0,0)])
        for i in 0..<42 {
            let u = rand(i+side*200)*287
            let v = 150-u*0.46
            let h = (310-u)*(0.24+rand(i+34)*0.55)
            for k in 0...4 {
                let a = v+Double(k)*h*0.14
                let r = h*(0.18-Double(k)*0.02)
                path([(u-r,a),(u+r,a),(u,a+h*0.45)])
            }
        }
        c.restoreGState()
    }
}
func bitmap(_ size:Int)->CGContext {
    CGContext(data:nil,width:size,height:size,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
}
func png(_ context:CGContext,_ name:String) throws {
    let image = NSBitmapImageRep(cgImage:context.makeImage()!)
    try image.representation(using:.png,properties:[:])!.write(to:root.appendingPathComponent(name+".png"))
}
for size in [120,152,167,180,1024] {
    let c=bitmap(size)
    let s=Double(size)/1024
    c.scaleBy(x:s,y:s)
    let ink = CGColor(red: 0.09, green: 0.075, blue: 0.07, alpha: 1)
    c.setFillColor(ink)
    c.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
    c.setStrokeColor(CGColor(red: 1, green: 0.88, blue: 0.68, alpha: 1))
    c.setLineWidth(112)
    c.move(to: CGPoint(x: 222, y: 162))
    c.addLine(to: CGPoint(x: 222, y: 544))
    c.addArc(center: CGPoint(x: 512, y: 544), radius: 290, startAngle: .pi, endAngle: 0, clockwise: true)
    c.addLine(to: CGPoint(x: 802, y: 452))
    c.strokePath()
    c.setFillColor(CGColor(red: 1, green: 0.44, blue: 0.18, alpha: 1))
    c.fillEllipse(in: CGRect(x: 373, y: 369, width: 278, height: 278))
    c.move(to: CGPoint(x: 504, y: 308))
    c.addLine(to: CGPoint(x: 694, y: 308))
    c.addLine(to: CGPoint(x: 858, y: 162))
    c.addLine(to: CGPoint(x: 668, y: 162))
    c.fillPath()
    c.setFillColor(ink)
    c.move(to: CGPoint(x: 475, y: 436))
    c.addLine(to: CGPoint(x: 598, y: 508))
    c.addLine(to: CGPoint(x: 475, y: 580))
    c.fillPath()
    try png(c,"Ruins\(size)")
}
for scene in 0...2 {
    let writer = try AVAssetWriter(outputURL:root.appendingPathComponent("isle\(scene).mp4"),fileType:.mp4)
    let input=AVAssetWriterInput(mediaType:.video,outputSettings:[AVVideoCodecKey:AVVideoCodecType.h264,AVVideoWidthKey:960,AVVideoHeightKey:540,AVVideoCompressionPropertiesKey:[AVVideoAverageBitRateKey:1400000]])
    let adapter=AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,kCVPixelBufferWidthKey as String:960,kCVPixelBufferHeightKey as String:540])
    writer.add(input)
    guard writer.startWriting() else { fatalError(String(describing:writer.error)) }
    writer.startSession(atSourceTime:.zero)
    for f in 0..<480 {
        while !input.isReadyForMoreMediaData {
            guard writer.status == .writing else { fatalError(String(describing:writer.error)) }
            Thread.sleep(forTimeInterval:0.005)
        }
        try autoreleasepool {
            var raw:CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil,adapter.pixelBufferPool!,&raw)
            let pixel=raw!
            CVPixelBufferLockBaseAddress(pixel,[])
            let info=CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
            let c=CGContext(data:CVPixelBufferGetBaseAddress(pixel),width:960,height:540,bitsPerComponent:8,bytesPerRow:CVPixelBufferGetBytesPerRow(pixel),space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:info)!
            draw(c,scene,Double(f)/24)
            if f==120 { try png(c,"isle\(scene)") }
            CVPixelBufferUnlockBaseAddress(pixel,[])
            guard adapter.append(pixel,withPresentationTime:CMTime(value:Int64(f),timescale:24)) else { fatalError("frame") }
        }
    }
    input.markAsFinished()
    let done=DispatchSemaphore(value:0)
    writer.finishWriting { done.signal() }
    done.wait()
    guard writer.status == .completed else { fatalError(String(describing:writer.error)) }
}
