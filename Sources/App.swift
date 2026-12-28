import Combine
import SwiftUI

/// 칸마다 있는 입력창의 글. 칸과 따로 두어, 글자를 칠 때마다 그 칸의 답을 다시 그리지 않게 한다.
@MainActor
final class Draft: ObservableObject {
    @Published var text = ""
    @Published private(set) var focusCount = 0          // 늘리면 입력창에 커서를 둔다
    let basket = Basket()
    /// 적던 글은 지우지 않고 뒤에 붙인다
    func add(_ s: String) { text += (text.isEmpty ? "" : "\n") + s; focus() }
    func focus() { focusCount += 1 }
}

/// 모두에게 묻는 입력창과 답하는 네 곳
@MainActor
final class AskModel: ObservableObject {
    let solar = AgentEngine(.solar), hermes = AgentEngine(.hermes), daum = Daum(), freebuff = Freebuff()
    @Published var draft = ""
    let basket = Basket()
    let drafts = Service.allCases.map { _ in Draft() }          // 한 곳에만 묻는 입력창
    @Published var focusCount = 0          // 늘리면 입력창에 커서를 둔다
    @Published var split: [Int: [CGFloat]] = [4: [0.25, 0.25, 0.25, 0.25], 2: [0.5, 0.5]]      // 한 줄에 놓인 칸 수마다 칸들이 나눠 갖는 비율
    @Published private(set) var talking = false          // 이어서 물을 대화가 있다
    @Published private(set) var busy = [false, false, false, false]          // 답하는 중인 곳
    @Published private(set) var waiting = false          // 승인이나 로그인처럼 사람이 해 줄 일을 기다린다
    private(set) var shown = false          // 창이 열려 있다
    private(set) var awake: NSObjectProtocol?
    private var watching: AnyCancellable?, resting: Task<Void, Never>?

    var running: Bool { busy.contains(true) }
    static let first = "한번에 물어 보세요"
    var hint: String { talking ? "모두에 이어서 물어보기" : Self.first }

    init() {
        watching = Publishers.MergeMany(solar.objectWillChange, hermes.objectWillChange, daum.objectWillChange, freebuff.objectWillChange)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        freebuff.left = { [weak self] in self?.focusCount += 1 }
        #if STRESS
        if Stress.services.contains("freebuff") { freebuff.start() }
        if Stress.services.contains("daum") { daum.start() }
        #else
        freebuff.start(); daum.start()
        // open -a "Ask All" --args --ask "질문"   다른 프로그램이 부를 수도 있으므로 입력창에 넣기만 하고, 보내는 것은 사람이 한다
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "--ask"), i + 1 < a.count { draft = Self.clean(a[i + 1]) }
        #endif
    }

    /// 네 곳의 상태를 한데 모은다. 달라졌을 때만 알려서, 답을 받는 동안 창 전체를 다시 그리지 않게 한다.
    private func look() {
        let t = !solar.question.isEmpty || !hermes.question.isEmpty || daum.asked || freebuff.asked
        let b = [solar.phase == .running, hermes.phase == .running, daum.busy, freebuff.state == .running]
        let w = !solar.permissions.isEmpty || !hermes.permissions.isEmpty || solar.needsLogin || hermes.needsModel != nil || daum.working && !daum.busy || freebuff.asked && [.login, .taken].contains(freebuff.state)
        if t != talking { talking = t }
        if b != busy { busy = b; stayAwake() }
        if w != waiting { waiting = w }
    }
    /// 창이 가려지거나 닫혀 있어도 답하는 동안에는 시스템이 앱을 느리게 하지 않게 한다
    private func stayAwake() {
        if running { awake = awake ?? ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "답변 받는 중") }
        else if let a = awake { ProcessInfo.processInfo.endActivity(a); awake = nil }
    }

    /// 네 곳 모두에 묻는다. 대화가 있으면 이어서 묻는다.
    func send() {
        let q = Self.clean(draft)
        guard !q.isEmpty, basket.busy == 0 else { return }
        draft = ""; ask(q, files: basket.take())
    }
    func ask(_ q: String, files: [URL] = []) { solar.ask(q, files: files); hermes.ask(q, files: files); daum.ask(q, files: files); freebuff.ask(q, files: files) }
    /// Control+Enter나 붙여 넣은 글에 든 특수한 줄바꿈 문자를 보통 줄바꿈으로 바꾼다
    static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: "[\u{2028}\u{2029}\u{85}\u{0b}\u{0c}]|\r\n?", with: "\n", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 네 곳 모두 새 대화로
    func newChat() {
        solar.newChat(); hermes.newChat(); daum.newChat(); freebuff.newChat()
        focusCount += 1
    }

    func stop() { solar.stop(); hermes.stop(); daum.stop(); freebuff.stop() }

    /// 창이 닫히고 둥둥이만 남았다. 받던 답을 마저 받은 뒤 켜 둔 프로그램을 끈다. 대화는 남아 있어 다시 물으면 이어진다.
    /// freebuff는 켜 두기만 해도 세션 시간이 줄어들고, Hermes는 메모리를 많이 쓴다.
    func rest() {
        shown = false; resting?.cancel()
        resting = Task {
            while !Task.isCancelled {
                let done = [solar.rest(), hermes.rest(), await freebuff.rest()]
                if !done.contains(false) { return }
                try? await Task.sleep(for: .seconds(2 * Helper.patience))
            }
        }
    }
    /// 창이 열렸다. 껐던 freebuff를 다시 켠다. 나머지는 물을 때 켜진다.
    func wake() {
        shown = true
        guard let r = resting else { return }
        resting = nil; r.cancel()
        Task { await r.value; if shown { freebuff.start() } }
    }

    /// 앱을 끝내기 전에 실행한 프로그램을 모두 끝낸다
    func close() async {
        resting?.cancel()
        async let a: Void = solar.quit(), b: Void = hermes.quit(), c: Void = freebuff.close()
        _ = await (a, b, c)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) lazy var model = AskModel()
    private(set) lazy var buddy = Buddy(model) { [weak self] in self?.show() }
    private(set) lazy var updater = Updater { [weak self] in self?.model.talking == true }
    var openWindow: () -> Void = {}
    private enum Step { case running, closing, closed }
    private var step = Step.running

    func applicationDidFinishLaunching(_ n: Notification) {
        buddy.start(); updater.start()
        buddy.news = { [weak self] in
            guard let u = self?.updater else { return nil }
            switch u.state { case .ready(let v), .manual(let v): return (v, { self?.open(); u.show() }); default: return nil }
        }
    }

    /// 창을 앞으로 꺼낸다. 닫혀 있으면 새로 연다.
    func show() { openWindow(); NSApplication.shared.activate(ignoringOtherApps: true) }
    /// 창이 닫힌 채로 메뉴에서 고르면 보이지 않는 곳에서 일어난다. 창부터 연다.
    func open() { if !model.shown { show() } }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool { show(); return false }

    /// 창이 닫혔다. 둥둥이가 있으면 남아서 쉬고, 숨겼으면 앱도 끝낸다. 끝내면서 창을 숨길 때도 불린다.
    func closed() {
        guard step == .running else { return }
        if buddy.stays { model.rest(); buddy.seen() } else { Quit.now() }
    }
    /// 여기에 맡기지 않고 closed에서 정한다. macOS는 창을 ⌘H로 가렸거나 이미 닫은 채로 둥둥이를 숨길 때도 이것을 물어서, 창을 닫지도 않았는데 앱이 끝난다.
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }

    /// freebuff가 세션을 반납할 틈을 준다. 창은 바로 닫힌 것처럼 보인다. 다 닫은 뒤에 또 물으면 바로 끝낸다. 미루면 답할 사람이 없어 영영 끝나지 않는다.
    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply {
        if step == .closed { return .terminateNow }
        if step == .closing { return .terminateLater }
        step = .closing
        for w in s.windows where w is NSPanel || !updater.installing { w.orderOut(nil) }          // 업데이트하는 동안에는 어디까지 했는지 보이게 창을 둔다
        Task { await model.close(); Attach.clear(); await updater.finish(); step = .closed; s.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}

#if !STRESS   // 테스트는 자체 main을 쓴다
@main
#endif
struct AskAllApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @Environment(\.openWindow) private var openWindow
    init() { signal(SIGPIPE, SIG_IGN) }
    var body: some Scene {
        let model = delegate.model, _ = delegate.openWindow = { openWindow(id: "main") }
        Window("Ask All", id: "main") {
            ContentView(model: model, updater: delegate.updater).onAppear { model.wake(); delegate.buddy.follow() }.onDisappear { delegate.closed() }
        }
        .defaultSize(width: 1560, height: 860)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("Ask All에 관하여", action: Self.about)
                Button("업데이트 확인…") { delegate.open(); Task { await delegate.updater.check(byHand: true) } }
                UpdateToggle(updater: delegate.updater)
            }
            CommandGroup(replacing: .newItem) {
                Button("새 대화") { delegate.open(); model.newChat() }.keyboardShortcut("n")
                Button("중지") { model.stop() }.keyboardShortcut(".")
                Button("질문 입력") { delegate.open(); model.focusCount += 1 }.keyboardShortcut("l")
            }
            CommandGroup(before: .windowList) { BuddyToggle(buddy: delegate.buddy) }
            CommandGroup(replacing: .help) { Button("Ask All 안내와 문의") { Browser.open(Self.home) } }
        }
    }

    private static let home = URL(string: "https://github.com/hunkim/askall")!

    /// 버전과, 앱에 든 공개 소프트웨어의 사용 조건
    @MainActor static func about() {
        let terms = Bundle.main.url(forResource: "xterm-LICENSE", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        let text = "질문 하나를 SolarWorks, Hermes, Daum AI, Freebuff에 한 번에 보냅니다.\n\n터미널 화면은 xterm.js로 그립니다.\n\n" + terms
        NSApplication.shared.orderFrontStandardAboutPanel(options: [.credits: NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])])
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
}

private struct UpdateToggle: View {
    @ObservedObject var updater: Updater
    var body: some View { Toggle("자동 업데이트", isOn: $updater.automatic) }
}
private struct BuddyToggle: View {
    @ObservedObject var buddy: Buddy
    var body: some View { Toggle("둥둥이 보이기", isOn: Binding(get: { buddy.away == nil }, set: { buddy.hide(until: $0 ? nil : .distantFuture) })).keyboardShortcut("d", modifiers: [.command, .shift]) }
}
