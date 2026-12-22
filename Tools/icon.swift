// 画 app 图标：嘟嘟趴在一叠卡片后面。跑 Tools/make-icon.sh 生成；想换毛色改下面几个颜色就行
import AppKit

func rgb(_ h: Int, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a) }
let fur = rgb(0xF6A549), stripe = rgb(0xD97B22), muzzle = rgb(0xFFF1DE), inner = rgb(0xF7A8A0), dark = rgb(0x2B2130)

let size = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSBezierPath { NSBezierPath(ovalIn: NSRect(x: x - w / 2, y: y - h / 2, width: w, height: h)) }
func box(_ r: NSRect, _ radius: CGFloat) -> NSBezierPath { NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius) }
func fill(_ p: NSBezierPath, _ c: NSColor) { c.setFill(); p.fill() }
func shadowed(_ blur: CGFloat, _ body: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    let s = NSShadow(); s.shadowColor = rgb(0x000000, 0.32); s.shadowBlurRadius = blur; s.shadowOffset = NSSize(width: 0, height: -10); s.set()
    body(); NSGraphicsContext.restoreGraphicsState()
}
func triangle(_ a: NSPoint, _ b: NSPoint, _ c: NSPoint, round: CGFloat) -> NSBezierPath {
    let p = NSBezierPath()
    p.move(to: NSPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2))
    p.appendArc(from: b, to: c, radius: round); p.appendArc(from: c, to: a, radius: round); p.appendArc(from: a, to: b, radius: round)
    p.close(); return p
}

let shape = box(NSRect(x: 100, y: 100, width: 824, height: 824), 185)
shape.addClip()
NSGradient(starting: rgb(0x3A3FA8), ending: rgb(0x8E7BFF))!.draw(in: shape.bounds, angle: 90)

// 后面两张卡片
func card(_ r: NSRect, _ header: NSColor, lines: Int) {
    shadowed(30) { fill(box(r, 44), .white) }
    NSGraphicsContext.saveGraphicsState(); box(r, 44).addClip()
    fill(NSBezierPath(rect: NSRect(x: r.minX, y: r.maxY - 84, width: r.width, height: 84)), header)
    for i in 0..<lines { fill(box(NSRect(x: r.minX + 44, y: r.maxY - 146 - CGFloat(i) * 56, width: (r.width - 88) * (i == lines - 1 ? 0.55 : 1), height: 24), 12), rgb(0xCDD1DE)) }
    NSGraphicsContext.restoreGraphicsState()
}
card(NSRect(x: 150, y: 190, width: 260, height: 270), rgb(0x2ED3A0), lines: 3)
card(NSRect(x: 614, y: 190, width: 260, height: 270), rgb(0xFF6F91), lines: 3)

// 头
shadowed(34) {
    let head = NSBezierPath()
    for s in [-1.0, 1.0] as [CGFloat] {
        head.append(triangle(NSPoint(x: 512 + s * 222, y: 600), NSPoint(x: 512 + s * 208, y: 866), NSPoint(x: 512 + s * 40, y: 740), round: 34))
    }
    fill(head, fur); fill(oval(512, 590, 500, 400), fur)
}
fill(oval(512, 590, 500, 400), fur)
for s in [-1.0, 1.0] as [CGFloat] {
    fill(triangle(NSPoint(x: 512 + s * 196, y: 690), NSPoint(x: 512 + s * 188, y: 816), NSPoint(x: 512 + s * 100, y: 756), round: 20), inner)
    // 眼睛
    fill(oval(512 + s * 112, 602, 84, 104), dark); fill(oval(512 + s * 112 + 14, 626, 30, 34), .white); fill(oval(512 + s * 112 - 14, 578, 14, 16), rgb(0xFFFFFF, 0.8))
    fill(oval(512 + s * 178, 532, 70, 40), rgb(0xF7867A, 0.45))
    // 胡须
    let w = NSBezierPath(); w.lineWidth = 9; w.lineCapStyle = .round
    for (y0, y1) in [(548.0, 566.0), (522.0, 516.0)] as [(CGFloat, CGFloat)] { w.move(to: NSPoint(x: 512 + s * 196, y: y0)); w.line(to: NSPoint(x: 512 + s * 296, y: y1)) }
    rgb(0xFFFFFF, 0.9).setStroke(); w.stroke()
}
// 额头花纹
for (x, h) in [(0.0, 92.0), (-58.0, 66.0), (58.0, 66.0)] as [(CGFloat, CGFloat)] { fill(box(NSRect(x: 512 + x - 14, y: 778 - abs(x) * 0.12 - h, width: 28, height: h), 14), stripe) }
fill(oval(474, 520, 104, 84), muzzle); fill(oval(550, 520, 104, 84), muzzle)
fill(triangle(NSPoint(x: 484, y: 562), NSPoint(x: 540, y: 562), NSPoint(x: 512, y: 530), round: 9), rgb(0xE8736C))
let mouth = NSBezierPath(); mouth.lineWidth = 9; mouth.lineCapStyle = .round
mouth.appendArc(withCenter: NSPoint(x: 490, y: 524), radius: 22, startAngle: 200, endAngle: 360)
mouth.move(to: NSPoint(x: 512, y: 524)); mouth.appendArc(withCenter: NSPoint(x: 534, y: 524), radius: 22, startAngle: 180, endAngle: 340)
dark.setStroke(); mouth.stroke()

// 前面的大卡片，爪子搭在上沿
card(NSRect(x: 292, y: 150, width: 440, height: 320), rgb(0x2F8CFF), lines: 3)
for s in [-1.0, 1.0] as [CGFloat] {
    shadowed(14) { fill(box(NSRect(x: 512 + s * 128 - 52, y: 398, width: 104, height: 112), 52), fur) }
    for d in [-18.0, 18.0] as [CGFloat] { fill(box(NSRect(x: 512 + s * 128 + d - 4, y: 404, width: 8, height: 34), 4), stripe) }
}
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
