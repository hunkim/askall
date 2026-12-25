import AppKit

/// 둥둥이의 모습. 아이콘(Design/icon.swift)에서 왔다: 하얀 질문이 머리, 네 갈래 띠가 다리다. 다리 하나가 프로그램 하나이고, 답하는 중인 프로그램의 다리는 바쁘게 움직인다.
/// 움직임은 모두 Core Animation에 맡겨 둔다. 떠 있는 동안 앱은 일하지 않는다.
@MainActor
final class BuddyFace: NSView {
    enum Mark { case none, needed, done }          // needed: 승인이나 로그인을 기다린다, done: 안 보는 사이에 답이 끝났다
    static let side: CGFloat = 54
    private static let k = side / 100              // 그림은 100×100 안에서, 위에서 아래로 그린다

    var happy = false { didSet { if happy != oldValue { smile() } } }
    var busy = [false, false, false, false] { didSet { for i in 0..<4 where busy[i] != oldValue[i] { sway(i) } } }
    var mark = Mark.none { didSet { if mark != oldValue { drawMark() } } }

    private let floating = CALayer(), shade = CAShapeLayer(), badge = CALayer(), cross = CALayer()
    private var legs: [CAShapeLayer] = [], open = CALayer(), glad = CAShapeLayer(), blush = CAShapeLayer()
    private let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        draw()
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: 그림

    private static func rgb(_ h: Int, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a) }
    private static let hues: [[Int]] = [[0xFFE29A, 0xFFC247, 0xF28C05], [0x9CF3E0, 0x3FDCC0, 0x0B9C89], [0xB5D1FF, 0x6EA8FF, 0x2A62F5], [0xDCC4FF, 0xB98CFF, 0x7A3FE0]]

    private static func path(_ make: (CGMutablePath) -> Void) -> CGPath {
        let p = CGMutablePath(); make(p); var t = CGAffineTransform(scaleX: k, y: k); return p.copy(using: &t)!
    }
    private static func oval(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat) -> CGRect { CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2) }

    /// 다리 한 가닥. s: 흔들리는 정도 -1...1
    private static func leg(_ i: Int, _ s: CGFloat) -> CGPath {
        path { p in
            let n = CGFloat(i) - 1.5, r: CGFloat = 6.6, x = 50 + n * 13.8, y: CGFloat = 46, x1 = 50 + n * 18 + s * 5, end = [85, 92, 82, 89][i] - abs(s) * 1.6, low = end - r, h = low - y
            p.move(to: CGPoint(x: x - r, y: y))
            p.addCurve(to: CGPoint(x: x1 - r, y: low), control1: CGPoint(x: x - r, y: y + h * 0.5), control2: CGPoint(x: x1 - r - s * 7, y: low - h * 0.4))
            p.addCurve(to: CGPoint(x: x1, y: end), control1: CGPoint(x: x1 - r, y: low + r * 0.56), control2: CGPoint(x: x1 - r * 0.56, y: end))
            p.addCurve(to: CGPoint(x: x1 + r, y: low), control1: CGPoint(x: x1 + r * 0.56, y: end), control2: CGPoint(x: x1 + r, y: low + r * 0.56))
            p.addCurve(to: CGPoint(x: x + r, y: y), control1: CGPoint(x: x1 + r - s * 7, y: low - h * 0.4), control2: CGPoint(x: x + r, y: y + h * 0.5))
            p.closeSubpath()
        }
    }
    private static let head = path { p in
        p.move(to: CGPoint(x: 14, y: 37))
        p.addCurve(to: CGPoint(x: 50, y: 9), control1: CGPoint(x: 14, y: 19), control2: CGPoint(x: 30, y: 9))
        p.addCurve(to: CGPoint(x: 86, y: 37), control1: CGPoint(x: 70, y: 9), control2: CGPoint(x: 86, y: 19))
        p.addCurve(to: CGPoint(x: 66, y: 57), control1: CGPoint(x: 86, y: 51), control2: CGPoint(x: 78, y: 57))
        p.addLine(to: CGPoint(x: 34, y: 57))
        p.addCurve(to: CGPoint(x: 14, y: 37), control1: CGPoint(x: 22, y: 57), control2: CGPoint(x: 14, y: 51))
        p.closeSubpath()
    }

    private func draw() {
        let box = CGRect(x: (bounds.width - Self.side) / 2, y: (bounds.height - Self.side) / 2 + 2, width: Self.side, height: Self.side), all = CGRect(origin: .zero, size: box.size), ink = Self.rgb(0x1D2848)
        func shape(_ p: CGPath, _ fill: CGColor?, stroke: CGColor? = nil, _ width: CGFloat = 0) -> CAShapeLayer {
            let s = CAShapeLayer(); s.frame = all; s.path = p; s.fillColor = fill; s.strokeColor = stroke; s.lineWidth = width * Self.k; s.lineCap = .round; s.lineJoin = .round; return s
        }
        func gradient(_ colors: [CGColor], _ from: CGFloat, _ to: CGFloat, _ mask: CAShapeLayer) -> CAGradientLayer {
            let g = CAGradientLayer(); g.frame = all; g.colors = colors; g.startPoint = CGPoint(x: 0.5, y: from); g.endPoint = CGPoint(x: 0.5, y: to); g.mask = mask; return g
        }
        shade.frame = CGRect(x: box.minX + 26 * Self.k, y: box.minY + 94.5 * Self.k, width: 48 * Self.k, height: 5 * Self.k)
        shade.path = CGPath(ellipseIn: shade.bounds, transform: nil); shade.fillColor = Self.rgb(0x0A1230, 0.22)
        floating.frame = box
        for i in 0..<4 {
            let m = shape(Self.leg(i, 0), .black); legs.append(m)
            floating.addSublayer(gradient(Self.hues[i].map { Self.rgb($0) }, 0.5, 0.92, m))
        }
        let skin = gradient([Self.rgb(0xFFFFFF), Self.rgb(0xF6F9FF), Self.rgb(0xCFDCF8)], 0.09, 0.58, shape(Self.head, .black))
        let edge = shape(Self.head, nil, stroke: Self.rgb(0x8EA4D6, 0.75), 1.5)
        edge.shadowPath = Self.head; edge.shadowColor = Self.rgb(0x0A1230); edge.shadowOpacity = 0.22; edge.shadowRadius = 2.5; edge.shadowOffset = CGSize(width: 0, height: 1.5)
        floating.addSublayer(edge); floating.addSublayer(skin)
        skin.addSublayer(shape(Self.path { $0.addEllipse(in: Self.oval(33, 20, 9, 4), transform: CGAffineTransform(translationX: 33, y: 20).rotated(by: -0.45).translatedBy(x: -33, y: -20)) }, Self.rgb(0xFFFFFF)))

        blush = shape(Self.path { p in for x in [27.5, 72.5] { p.addEllipse(in: Self.oval(x, 43.5, 5.2, 3)) } }, Self.rgb(0xFF9DB8, 0.62))
        floating.addSublayer(blush)
        open.frame = CGRect(x: 0, y: (36 - 50) * Self.k, width: all.width, height: all.height)          // 눈 높이를 가운데에 두고 감았다 뜬다
        for x in [38.5, 61.5] {
            open.addSublayer(shape(Self.path { $0.addEllipse(in: Self.oval(x, 50, 5, 6.6)) }, ink))
            open.addSublayer(shape(Self.path { $0.addEllipse(in: Self.oval(x + 1.7, 47.4, 1.9, 1.9)) }, .white))
        }
        floating.addSublayer(open)
        glad = shape(Self.path { p in
            for x in [38.5, 61.5] { p.move(to: CGPoint(x: x - 5, y: 38.5)); p.addQuadCurve(to: CGPoint(x: x + 5, y: 38.5), control: CGPoint(x: x, y: 28.5)) }
        }, nil, stroke: ink, 3); glad.isHidden = true
        floating.addSublayer(glad)
        floating.addSublayer(shape(Self.path { $0.move(to: CGPoint(x: 45.6, y: 44.5)); $0.addQuadCurve(to: CGPoint(x: 54.4, y: 44.5), control: CGPoint(x: 50, y: 50)) }, nil, stroke: ink, 2.4))

        cross.frame = CGRect(x: bounds.width - 21, y: 3, width: 17, height: 17); cross.isHidden = true
        let disc = CAShapeLayer(); disc.frame = cross.bounds; disc.path = CGPath(ellipseIn: cross.bounds.insetBy(dx: 0.5, dy: 0.5), transform: nil); disc.fillColor = CGColor(gray: 0.16, alpha: 0.92)
        let bars = CAShapeLayer(), b = cross.bounds.insetBy(dx: 5.6, dy: 5.6), x = CGMutablePath(); bars.frame = cross.bounds
        x.move(to: b.origin); x.addLine(to: CGPoint(x: b.maxX, y: b.maxY)); x.move(to: CGPoint(x: b.maxX, y: b.minY)); x.addLine(to: CGPoint(x: b.minX, y: b.maxY))
        bars.path = x; bars.strokeColor = .white; bars.lineWidth = 1.6; bars.lineCap = .round
        cross.addSublayer(disc); cross.addSublayer(bars)
        badge.frame = CGRect(x: 4, y: 4, width: 17, height: 17); badge.isHidden = true
        for l in [shade, floating, badge, cross] { layer!.addSublayer(l) }
        for i in 0..<4 { sway(i) }
        float()
    }

    /// 화면 배율에 맞춰 또렷하게 그린다
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        func sharpen(_ l: CALayer) { l.contentsScale = window?.backingScaleFactor ?? 2; l.mask.map(sharpen); l.sublayers?.forEach(sharpen) }
        layer.map(sharpen)
    }

    private func drawMark() {
        badge.sublayers = nil; badge.isHidden = mark == .none
        guard mark != .none else { return }
        let disc = CAShapeLayer(), sign = CAShapeLayer(), p = CGMutablePath(); disc.frame = badge.bounds; sign.frame = badge.bounds
        disc.path = CGPath(ellipseIn: badge.bounds.insetBy(dx: 1, dy: 1), transform: nil); disc.fillColor = Self.rgb(mark == .needed ? 0xE5480F : 0x2A62F5); disc.strokeColor = .white; disc.lineWidth = 1.5
        if mark == .needed { p.move(to: CGPoint(x: 8.5, y: 5)); p.addLine(to: CGPoint(x: 8.5, y: 9)); p.move(to: CGPoint(x: 8.5, y: 12)); p.addLine(to: CGPoint(x: 8.5, y: 12.05)) }
        else { p.move(to: CGPoint(x: 5.4, y: 8.8)); p.addLine(to: CGPoint(x: 7.6, y: 11)); p.addLine(to: CGPoint(x: 11.6, y: 6.4)) }
        sign.path = p; sign.strokeColor = .white; sign.fillColor = nil; sign.lineWidth = 1.9; sign.lineCap = .round; sign.lineJoin = .round
        badge.addSublayer(disc); badge.addSublayer(sign)
        viewDidChangeBackingProperties()
    }

    // MARK: 마우스

    var entered: () -> Void = {}, left: () -> Void = {}, pressed: () -> Void = {}, choices: () -> Void = {}, moving: () -> Void = {}, moved: () -> Void = {}
    private var grab: (mouse: NSPoint, window: NSPoint)?, dragged = false, onCross = false

    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { entered() }
    override func mouseExited(with e: NSEvent) { left() }
    override func rightMouseDown(with e: NSEvent) { choices() }
    override func mouseDown(with e: NSEvent) {
        if e.modifierFlags.contains(.control) { return choices() }
        grab = window.map { (NSEvent.mouseLocation, $0.frame.origin) }; dragged = false
        onCross = !cross.isHidden && cross.frame.insetBy(dx: -2, dy: -2).contains(convert(e.locationInWindow, from: nil))
    }
    /// 끌면 따라다닌다
    override func mouseDragged(with e: NSEvent) {
        guard let g = grab else { return }
        let m = NSEvent.mouseLocation, x = m.x - g.mouse.x, y = m.y - g.mouse.y
        if hypot(x, y) > 3 { dragged = true }
        if dragged { window?.setFrameOrigin(NSPoint(x: g.window.x + x, y: g.window.y + y)); moving() }
    }
    override func mouseUp(with e: NSEvent) {
        guard grab != nil else { return }
        grab = nil
        if dragged { moved() } else if onCross { choices() } else { pressed() }
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { "둥둥이: Ask All 열기" }
    override func accessibilityPerformPress() -> Bool { pressed(); return true }
    override func accessibilityPerformShowMenu() -> Bool { choices(); return true }

    // MARK: 움직임

    private func forever(_ l: CALayer, _ key: String, _ values: [Any], _ times: [Double]? = nil, _ seconds: Double, _ delay: Double = 0) {
        guard !still else { return }
        let a = CAKeyframeAnimation(keyPath: key); a.values = values; a.keyTimes = times as [NSNumber]?; a.duration = seconds; a.repeatCount = .infinity; a.timeOffset = delay; a.isRemovedOnCompletion = false
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 40, preferred: 30)
        if values.count == 3 { a.timingFunctions = [.init(name: .easeInEaseOut), .init(name: .easeInEaseOut)] }
        l.add(a, forKey: key)
    }
    private func float() {
        forever(floating, "transform.translation.y", [0, -5, 0], nil, 3)
        forever(shade, "transform.scale.x", [1, 0.76, 1], nil, 3); forever(shade, "opacity", [1, 0.6, 1], nil, 3)
        forever(open, "transform.scale.y", [1, 1, 0.1, 1, 1, 0.1, 1], [0, 0.55, 0.57, 0.59, 0.94, 0.965, 1], 7.3)
        forever(open, "transform.translation.x", [0, 0, 1.6, 1.6, -1.6, -1.6, 0].map { $0 * 0.8 }, [0, 0.3, 0.34, 0.5, 0.55, 0.72, 1], 11)
    }
    private func sway(_ i: Int) {
        let reach = busy[i] ? 1.1 : 0.5, n = 16
        forever(legs[i], "path", (0...n).map { Self.leg(i, CGFloat(sin(Double($0) / Double(n) * 2 * .pi) * reach)) }, nil, busy[i] ? 0.72 : 3.4, Double(i) * (busy[i] ? 0.13 : 0.6))
    }
    private func smile() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        open.isHidden = happy; glad.isHidden = !happy; blush.opacity = happy ? 1.4 : 1; cross.isHidden = !happy
        CATransaction.commit()
        guard happy, !still, let l = layer else { return }
        let hop = CAKeyframeAnimation(keyPath: "sublayerTransform.translation.y"); hop.values = [0, -7, 0, -2, 0]; hop.keyTimes = [0, 0.35, 0.7, 0.85, 1]; hop.duration = 0.5
        l.add(hop, forKey: "hop")
    }
}
