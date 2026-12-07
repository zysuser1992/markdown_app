// 生成应用图标：渐变圆角底 + 白色 Markdown 标志
// 用法: swift Tools/makeicon.swift <输出.png>
import AppKit

let size: CGFloat = 1024
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()

// 背景（macOS 图标网格：四周留 64pt）
let bgRect = NSRect(x: 64, y: 64, width: 896, height: 896)
let bgPath = NSBezierPath(roundedRect: bgRect, xRadius: 200, yRadius: 200)
let gradient = NSGradient(colors: [
    NSColor(srgbRed: 0.29, green: 0.42, blue: 0.97, alpha: 1),
    NSColor(srgbRed: 0.55, green: 0.36, blue: 0.96, alpha: 1),
])!
gradient.draw(in: bgPath, angle: -45)

// Markdown 标志（设计坐标 208x128，y 向下）
let scale: CGFloat = 640 / 208
let markWidth = 208 * scale
let markHeight = 128 * scale
let tx = (size - markWidth) / 2
let ty = (size - markHeight) / 2 + markHeight  // 翻转 y

var transform = AffineTransform(translationByX: tx, byY: ty)
transform.scale(x: scale, y: -scale)

NSColor.white.setStroke()
NSColor.white.setFill()

// 外框
let border = NSBezierPath(roundedRect: NSRect(x: 10, y: 10, width: 188, height: 108), xRadius: 14, yRadius: 14)
border.lineWidth = 10
border.transform(using: transform)
border.stroke()

// 字母 M
let mPoints: [(CGFloat, CGFloat)] = [
    (30, 98), (30, 30), (50, 30), (70, 55), (90, 30), (110, 30),
    (110, 98), (90, 98), (90, 59), (70, 84), (50, 59), (50, 98),
]
let mPath = NSBezierPath()
for (i, p) in mPoints.enumerated() {
    if i == 0 { mPath.move(to: NSPoint(x: p.0, y: p.1)) }
    else { mPath.line(to: NSPoint(x: p.0, y: p.1)) }
}
mPath.close()
mPath.transform(using: transform)
mPath.fill()

// 下箭头
let arrowPoints: [(CGFloat, CGFloat)] = [
    (155, 98), (125, 65), (145, 65), (145, 30), (165, 30), (165, 65), (185, 65),
]
let arrowPath = NSBezierPath()
for (i, p) in arrowPoints.enumerated() {
    if i == 0 { arrowPath.move(to: NSPoint(x: p.0, y: p.1)) }
    else { arrowPath.line(to: NSPoint(x: p.0, y: p.1)) }
}
arrowPath.close()
arrowPath.transform(using: transform)
arrowPath.fill()

image.unlockFocus()

guard CommandLine.arguments.count > 1,
      let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    fputs("生成图标失败\n", stderr)
    exit(1)
}
try! png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
print("图标已生成: \(CommandLine.arguments[1])")