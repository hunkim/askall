import Combine
import SwiftUI

/// 화면 위를 떠다니는 둥둥이. 마우스를 올리면 옆에 입력창이 나오고, 물으면 창이 열리며 네 곳이 답한다. 누르면 창을 연다.
/// 둥둥이가 있으면 창을 닫아도 앱이 끝나지 않는다.
@MainActor
final class Buddy: NSObject, ObservableObject, NSWindowDelegate {
    /// 언제까지 숨어 있나. 없으면 나와 있고, distantFuture면 다시 부를 때까지 숨는다.
    @Published private(set) var away: Date?
    var stays: Bool { away != .distantFuture }          // 나와 있거나 잠시 뒤에 돌아온다

    let face = BuddyFace(frame: NSRect(x: 0, y: 0, width: 66, height: 66)), draft = Draft()
    private(set) var body: BuddyPanel!, pill: BuddyPanel!
    var news: () -> (version: String, show: () -> Void)? = { nil }          // 받아 둔 새 버전
    private let model: AskModel, open: () -> Void
    private var waking: Task<Void, Never>?, coming: Task<Void, Never>?, leaving: Task<Void, Never>?, watching: AnyCancellable?
    private var covered = false          // 전체 화면이라 비켜 있다
    private var ran = false              // 답하는 중이었다
    private var tall: CGFloat = 49       // 입력창의 높이. 여러 줄을 적으면 늘어난다
    static let wide: CGFloat = 300, margin: CGFloat = 28          // margin: 입력창의 그림자가 놓일 자리
    #if STRESS
    static var screens: () -> [NSRect] = { NSScreen.screens.map(\.visibleFrame) }, typing = { false }
    #else
    static func screens() -> [NSRect] { ([NSScreen.main].compactMap { $0 } + NSScreen.screens).map(\.visibleFrame) }
    /// 글쇠를 언제 눌렀는지만 묻는다. 무엇을 눌렀는지는 알 수 없고 권한도 필요 없다.
    static func typing() -> Bool {
        func ago(_ t: CGEventType) -> Double { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: t) }
        return typing(key: ago(.keyDown), mouse: ago(.mouseMoved))
    }
    #endif
    /// 마지막으로 글쇠를 누르고 마우스를 움직인 지 몇 초 지났는지로, 다른 곳에 글을 치는 중인지 본다.
    /// 마우스를 둥둥이 위에 치워 두고 글을 치는 사람도 있다. 잠깐 멈췄을 때 열리면 이어서 친 글이 이리로 들어오므로, 마우스를 다시 움직일 때까지 기다린다.
    static func typing(key: Double, mouse: Double) -> Bool { key < max(0.8, mouse) }

    init(_ model: AskModel, open: @escaping () -> Void) {
        self.model = model; self.open = open
        super.init()
        body = BuddyPanel(face, typing: false)
        pill = BuddyPanel(BuddyPill(BuddyField(model: model, draft: draft, send: { [weak self] in self?.send() }, close: { [weak self] in self?.fold(clear: true) }, sized: { [weak self] in self?.grow($0) }),
                                    entered: { [weak self] in self?.leaving?.cancel() }, left: { [weak self] in self?.leave() }), typing: true)
        pill.delegate = self; pill.animationBehavior = .utilityWindow
        face.entered = { [weak self] in self?.come() }; face.left = { [weak self] in self?.leave() }
        face.pressed = { [weak self] in self?.fold(); self?.open() }; face.choices = { [weak self] in self?.popMenu() }
        face.moving = { [weak self] in if self?.pill.isVisible == true { self?.place() } }
        face.moved = { [weak self] in self.map { Settings.store.set(NSStringFromPoint($0.body.frame.origin), forKey: "buddyAt") } }
    }

    func start() {
        settle(Settings.store.string(forKey: "buddyAt").map(NSPointFromString))
        hide(until: Settings.store.object(forKey: "buddyAway") as? Date)
        for n in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in
                self?.look()
                try? await Task.sleep(for: .seconds(0.7)); self?.look()          // 전환이 끝난 뒤에 한 번 더 본다
            } }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self.map { $0.settle($0.body.frame.origin) } } }
        let active = NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        watching = Publishers.Merge3(model.$busy.map { _ in }, model.$waiting.map { _ in }, active.map { _ in }).receive(on: DispatchQueue.main).sink { [weak self] in MainActor.assumeIsolated { self?.follow() } }
    }

    // MARK: 숨기와 나타나기

    /// nil이면 바로 나타난다. 정한 때가 되면 돌아오고, 그사이 앱을 다시 켜도 이어진다.
    func hide(until d: Date?) {
        waking?.cancel(); waking = nil
        away = d.flatMap { $0 > Date() ? $0 : nil }
        Settings.store.set(away, forKey: "buddyAway")
        if let away, stays {
            waking = Task { try? await Task.sleep(for: .seconds(away.timeIntervalSinceNow)); if !Task.isCancelled { hide(until: nil) } }
        }
        look()
    }

    private func look() {
        covered = away == nil && isCovered()
        if away == nil, !covered { if !body.isVisible { settle(body.frame.origin); body.orderFrontRegardless() } }
        else { fold(); body.orderOut(nil) }
    }

    /// 어느 화면엔가 반 넘게 보이는 자리에만 둔다. 모니터를 빼면 있던 자리가 화면 밖일 수 있다.
    private func settle(_ p: NSPoint?) {
        let size = body.frame.size, all = Self.screens()
        if let p, all.contains(where: { let r = $0.intersection(NSRect(origin: p, size: size)); return r.width > size.width / 2 && r.height > size.height / 2 }) { body.setFrameOrigin(p) }
        else if let s = all.first { body.setFrameOrigin(NSPoint(x: s.maxX - size.width - 10, y: s.minY + 110)) }
    }

    /// 영상이나 발표가 화면을 꽉 채웠나: 둥둥이가 있는 화면에 메뉴 막대가 없고 화면만 한 창이 있다. 창의 자리만 읽으므로 화면 기록 권한이 필요 없다.
    private func isCovered() -> Bool {
        let at = NSPoint(x: body.frame.midX, y: body.frame.midY)
        guard let first = NSScreen.screens.first, let screen = NSScreen.screens.first(where: { $0.frame.contains(at) }),
              let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] else { return false }
        var f = screen.frame; f.origin.y = first.frame.maxY - f.maxY          // 창 목록은 왼쪽 위에서 잰다
        let bar = Int(CGWindowLevelForKey(.mainMenuWindow)), top = Int(CGWindowLevelForKey(.floatingWindow))
        var full = false
        for w in windows {
            guard let level = w[kCGWindowLayer as String] as? Int, let d = w[kCGWindowBounds as String] as? NSDictionary, let b = CGRect(dictionaryRepresentation: d), b.minX <= f.minX, b.maxX >= f.maxX else { continue }
            if level == bar, b.minY == f.minY { return false }
            if (0...top).contains(level), b.minY <= f.minY + screen.safeAreaInsets.top, b.maxY >= f.maxY { full = true }
        }
        return full
    }

    // MARK: 입력창

    /// 지나가던 마우스에는 열리지 않게 잠깐 머물러야 연다. 열면 글쇠를 가져오므로, 다른 곳에 글을 치는 동안에는 기다린다.
    private func come() {
        leaving?.cancel(); coming?.cancel()
        coming = Task {
            repeat { try? await Task.sleep(for: .milliseconds(90)) } while !Task.isCancelled && Self.typing()
            if !Task.isCancelled { unfold() }
        }
    }
    func unfold() {
        guard body.isVisible, !pill.isVisible else { return }
        face.happy = true
        place(); pill.orderFrontRegardless(); pill.makeKey(); body.orderFrontRegardless()
        draft.focus()
    }
    /// 숨기면 쓰던 앱으로 글자 입력이 돌아간다. 적던 글은 Esc를 누르거나 보냈을 때만 지운다.
    func fold(clear: Bool = false) {
        coming?.cancel(); leaving?.cancel()
        if clear { draft.text = "" }
        face.happy = false
        if pill.isVisible { pill.orderOut(nil) }
    }
    private func leave() {
        coming?.cancel(); leaving?.cancel()
        leaving = Task {
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled, !body.frame.union(pill.frame.insetBy(dx: Self.margin, dy: Self.margin)).contains(NSEvent.mouseLocation) else { return }
            if draft.text.isEmpty { fold() }          // 적던 글이 있으면 다른 곳을 누를 때까지 둔다
        }
    }
    func windowDidResignKey(_ n: Notification) { if pill.isVisible { fold() } }

    /// 둥둥이에게 물으면 언제나 새 대화로 시작한다. 앞 대화에 이어서 물으려면 창에서 묻는다.
    private func send() {
        let q = AskModel.clean(draft.text)
        guard !q.isEmpty else { return }
        fold(clear: true)
        model.newChat(); open(); model.ask(q)
    }

    /// 둥둥이 왼쪽에, 자리가 없으면 오른쪽에 놓는다. 여러 줄이 되면 위로 늘어난다.
    static func spot(_ b: NSRect, _ height: CGFloat, in s: NSRect) -> NSRect {
        let left = b.minX - 2 - wide, x = left >= s.minX + 6 ? left : b.maxX + 2, y = min(b.midY - 24, s.maxY - height - 6)
        return NSRect(x: x, y: max(y, s.minY + 6), width: wide, height: height).insetBy(dx: -margin, dy: -margin)
    }
    private func place() {
        let b = body.frame, s = Self.screens().max { $0.intersection(b).width * $0.intersection(b).height < $1.intersection(b).width * $1.intersection(b).height } ?? b
        pill.setFrame(Self.spot(b, tall, in: s), display: true)
    }
    private func grow(_ h: CGFloat) { if h > 0, abs(h - tall) > 0.5 { tall = h; if pill.isVisible { place() } } }

    // MARK: 알리기

    /// 답하는 중인 프로그램의 다리를 바쁘게 움직인다. 창을 보고 있지 않을 때 답이 끝났거나 승인을 기다리면 표시를 붙인다.
    func follow() {
        face.busy = model.busy
        if NSApplication.shared.isActive, model.shown { face.mark = .none }
        else if model.waiting { face.mark = .needed }
        else if ran, !model.running { face.mark = .done }
        else if face.mark == .needed { face.mark = .none }
        ran = model.running
    }
    /// 창을 닫았으면 거기까지는 본 것이다
    func seen() { face.mark = model.waiting ? .needed : .none }

    private func popMenu() { fold(); menu().popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil) }
    func menu() -> NSMenu {
        let m = NSMenu()
        if let n = news() { m.addItem(Choice("새 버전 \(n.version) 업데이트…", n.show)); m.addItem(.separator()) }
        for (title, hours) in [("1시간 스누즈", 1.0), ("3시간 스누즈", 3), ("1일 스누즈", 24)] { m.addItem(Choice(title) { [weak self] in self?.hide(until: Date().addingTimeInterval(hours * 3600)) }) }
        m.addItem(Choice("숨기기 (⌘⇧D로 다시 보기)") { [weak self] in self?.hide(until: .distantFuture) })
        m.addItem(.separator()); m.addItem(Choice("Ask All 종료") { Quit.now() })
        return m
    }
    private final class Choice: NSMenuItem {
        private let act: () -> Void
        init(_ title: String, _ act: @escaping () -> Void) { self.act = act; super.init(title: title, action: #selector(run), keyEquivalent: ""); target = self }
        required init(coder: NSCoder) { fatalError() }
        @objc private func run() { act() }
    }
}

/// 떠 있는 창. 누르거나 글을 써도 쓰던 앱이 뒤로 물러나지 않는다.
final class BuddyPanel: NSPanel {
    private let typing: Bool
    init(_ content: NSView, typing: Bool) {
        self.typing = typing
        super.init(contentRect: content.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        contentView = content
        isOpaque = false; backgroundColor = .clear; hasShadow = false; level = .floating; hidesOnDeactivate = false; canHide = false; isReleasedWhenClosed = false; isExcludedFromWindowsMenu = true
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
    }
    #if STRESS
    override var canBecomeKey: Bool { false }          // 시험하는 동안 쓰는 사람의 글자를 가로채지 않는다
    #else
    override var canBecomeKey: Bool { typing }
    #endif
}

/// 입력창이 놓이는 자리. 마우스가 드나드는 것을 알린다.
private final class BuddyPill: NSView {
    private let entered: () -> Void, left: () -> Void
    init(_ field: some View, entered: @escaping () -> Void, left: @escaping () -> Void) {
        self.entered = entered; self.left = left
        super.init(frame: NSRect(x: 0, y: 0, width: Buddy.wide + Buddy.margin * 2, height: 49 + Buddy.margin * 2))
        let host = NSHostingView(rootView: field); host.sizingOptions = []; host.frame = bounds; host.autoresizingMask = [.width, .height]
        addSubview(host)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { entered() }
    override func mouseExited(with e: NSEvent) { left() }
}

/// 둥둥이 옆의 입력창. 앱의 맨 아래 입력창과 같은 것이다.
private struct BuddyField: View {
    @ObservedObject var model: AskModel
    @ObservedObject var draft: Draft
    let send: () -> Void, close: () -> Void, sized: (CGFloat) -> Void
    var body: some View {
        AskField(hint: AskModel.first, text: $draft.text, running: model.running, focusCount: draft.focusCount, basket: draft.basket, attaches: false, send: send, stop: model.stop)
            .background(GeometryReader { g in Color.clear.onAppear { sized(g.size.height) }.onChange(of: g.size.height) { sized($1) } })
            .frame(width: Buddy.wide).fixedSize(horizontal: false, vertical: true)
            .frame(maxHeight: .infinity, alignment: .bottom).padding(Buddy.margin)
            .onExitCommand(perform: close)
    }
}
