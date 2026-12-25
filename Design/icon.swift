// 앱 아이콘을 그린다: 질문 하나(위의 입력창)가 네 갈래로 흘러 네 답이 된다.
//   swift Design/icon.swift   → Design/AppIcon.icns, Design/icon.png
import AppKit

func rgb(_ h: Int, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a)
}
let space = CGColorSpace(name: CGColorSpace.sRGB)!
// SolarWorks, Hermes, Daum, Freebuff. Sources/Theme.swift 의 색과 같다.
let hues: [(pale: Int, light: Int, deep: Int)] = [(0xFFF1CF, 0xFFC247, 0xF28C05), (0xD5FBF1, 0x3FDCC0, 0x0B9C89), (0xDCE9FF, 0x6EA8FF, 0x2A62F5), (0xF1E6FF, 0xB98CFF, 0x7A3FE0)]

func draw(_ px: Int) -> CGImage {
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    c.translateBy(x: 0, y: 1024); c.scaleBy(x: 1, y: -1)        // 위에서 아래로 그린다
    let small = px <= 32                                          // 작은 크기에서는 굵고 단순하게
    func linear(_ a: CGColor, _ b: CGColor, _ y0: CGFloat, _ y1: CGFloat) {
        c.drawLinearGradient(CGGradient(colorsSpace: space, colors: [a, b] as CFArray, locations: [0, 1])!, start: CGPoint(x: 0, y: y0), end: CGPoint(x: 0, y: y1), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    // 바탕: macOS 아이콘 규격(1024 안의 824)
    let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: plate, cornerWidth: 186, cornerHeight: 186, transform: nil)
    if !small {
        c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -12 * CGFloat(px) / 1024), blur: 28 * CGFloat(px) / 1024, color: rgb(0, 0.32))
        c.addPath(shape); c.setFillColor(rgb(0x141C33)); c.fillPath(); c.restoreGState()
    }
    c.saveGState(); c.addPath(shape); c.clip()
    linear(rgb(0x26335C), rgb(0x0D1326), 100, 924)
    // 질문에서 번지는 빛
    c.drawRadialGradient(CGGradient(colorsSpace: space, colors: [rgb(0x8FB0FF, 0.34), rgb(0x8FB0FF, 0)] as CFArray, locations: [0, 1])!,
        startCenter: CGPoint(x: 512, y: 290), startRadius: 0, endCenter: CGPoint(x: 512, y: 290), endRadius: 430, options: [])

    // 띠: 알약 아래에서 나란히 시작해 벌어지고 넓어진다
    let wide: CGFloat = small ? 134 : 130, gap: CGFloat = small ? 32 : 28
    let narrow: CGFloat = small ? 118 : 104, start: CGFloat = 280, ends: [CGFloat] = [764, 836, 700, 796]
    for i in 0..<4 {
        let k = CGFloat(i) - 1.5, h = hues[i], x0 = 512 + k * narrow, x1 = 512 + k * (wide + gap), end = ends[i], bend: CGFloat = 560
        let p = CGMutablePath()
        p.move(to: CGPoint(x: x0 - narrow / 2, y: start))
        p.addCurve(to: CGPoint(x: x1 - wide / 2, y: bend), control1: CGPoint(x: x0 - narrow / 2, y: 430), control2: CGPoint(x: x1 - wide / 2, y: 430))
        p.addArc(tangent1End: CGPoint(x: x1 - wide / 2, y: end), tangent2End: CGPoint(x: x1, y: end), radius: 48)
        p.addArc(tangent1End: CGPoint(x: x1 + wide / 2, y: end), tangent2End: CGPoint(x: x1 + wide / 2, y: bend), radius: 48)
        p.addLine(to: CGPoint(x: x1 + wide / 2, y: bend))
        p.addCurve(to: CGPoint(x: x0 + narrow / 2, y: start), control1: CGPoint(x: x1 + wide / 2, y: 430), control2: CGPoint(x: x0 + narrow / 2, y: 430))
        p.closeSubpath()
        c.saveGState(); c.addPath(p); c.clip()
        c.drawLinearGradient(CGGradient(colorsSpace: space, colors: [rgb(h.pale), rgb(h.light), rgb(h.deep)] as CFArray, locations: [0, 0.42, 1])!,
            start: CGPoint(x: 0, y: 330), end: CGPoint(x: 0, y: end), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.restoreGState()
    }
    // 질문
    let pill = small ? CGRect(x: 232, y: 196, width: 560, height: 156) : CGRect(x: 236, y: 206, width: 552, height: 148)
    c.saveGState()
    if !small { c.setShadow(offset: CGSize(width: 0, height: -8 * CGFloat(px) / 1024), blur: 26 * CGFloat(px) / 1024, color: rgb(0x050816, 0.5)) }
    c.addPath(CGPath(roundedRect: pill, cornerWidth: pill.height / 2, cornerHeight: pill.height / 2, transform: nil)); c.setFillColor(rgb(0xFFFFFF)); c.fillPath(); c.restoreGState()
    if !small {
        // 보내기 화살표
        c.setFillColor(rgb(0x1D2848)); c.fillEllipse(in: CGRect(x: 662, y: 228, width: 104, height: 104))
        c.setStrokeColor(rgb(0xFFFFFF)); c.setLineWidth(14); c.setLineCap(.round); c.setLineJoin(.round)
        c.move(to: CGPoint(x: 714, y: 305)); c.addLine(to: CGPoint(x: 714, y: 257)); c.move(to: CGPoint(x: 692, y: 277)); c.addLine(to: CGPoint(x: 714, y: 255)); c.addLine(to: CGPoint(x: 736, y: 277)); c.strokePath()
        // 입력 커서
        c.setFillColor(rgb(0x2A62F5)); c.addPath(CGPath(roundedRect: CGRect(x: 300, y: 246, width: 14, height: 68), cornerWidth: 7, cornerHeight: 7, transform: nil)); c.fillPath()
    }
    c.restoreGState()
    return c.makeImage()!
}

func save(_ i: CGImage, _ path: String) { try! NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path)) }
let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let set = NSTemporaryDirectory() + "AskAll-\(UUID().uuidString).iconset"
try! FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true)
for s in [16, 32, 128, 256, 512] {
    save(draw(s), "\(set)/icon_\(s)x\(s).png"); save(draw(s * 2), "\(set)/icon_\(s)x\(s)@2x.png")
}
save(draw(1024), here + "/icon.png")
let t = Process(); t.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil"); t.arguments = ["-c", "icns", set, "-o", here + "/AppIcon.icns"]
try! t.run(); t.waitUntilExit(); try? FileManager.default.removeItem(atPath: set)
