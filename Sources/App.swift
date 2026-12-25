import SwiftUI

/// 칸마다 있는 입력창의 글. 칸과 따로 두어, 글자를 칠 때마다 그 칸의 답을 다시 그리지 않게 한다.
@MainActor
final class Draft: ObservableObject {
    @Published var text = ""
    @Published private(set) var focusCount = 0          // 늘리면 입력창에 커서를 둔다
    /// 적던 글은 지우지 않고 뒤에 붙인다
    func add(_ s: String) { text += (text.isEmpty ? "" : "\n") + s; focusCount += 1 }
}

/// 모두에게 묻는 입력창과 답하는 네 곳
@MainActor
final class AskModel: ObservableObject {
    let solar = AgentEngine(.solar), hermes = AgentEngine(.hermes), daum = Daum(), freebuff = Freebuff()
    @Published var draft = ""
    let drafts = Service.allCases.map { _ in Draft() }          // 한 곳에만 묻는 입력창
    @Published var focusCount = 0          // 늘리면 입력창에 커서를 둔다

    init() {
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

    /// 네 곳 모두에 묻는다. 대화가 있으면 이어서 묻는다.
    func send() {
        let q = Self.clean(draft)
        guard !q.isEmpty else { return }
        draft = ""
        solar.ask(q); hermes.ask(q); daum.ask(q); freebuff.ask(q)
    }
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

    /// 앱을 끝내기 전에 실행한 프로그램을 모두 끝낸다
    func close() async {
        async let a: Void = solar.quit(), b: Void = hermes.quit(), c: Void = freebuff.close()
        _ = await (a, b, c)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var close: (() async -> Void)?
    private var closing = false
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }

    /// freebuff가 세션을 반납할 틈을 준다. 창은 바로 닫힌 것처럼 보인다.
    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply {
        guard let close else { return .terminateNow }
        if closing { return .terminateLater }
        closing = true
        s.windows.forEach { $0.orderOut(nil) }
        Task { await close(); s.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}

#if !STRESS   // 테스트는 자체 main을 쓴다
@main
#endif
struct AskAllApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = AskModel()
    init() { signal(SIGPIPE, SIG_IGN) }
    var body: some Scene {
        Window("Ask All", id: "main") {
            ContentView(model: model).onAppear { delegate.close = { await model.close() } }
        }
        .defaultSize(width: 1560, height: 860)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .appInfo) { Button("Ask All에 관하여", action: Self.about) }
            CommandGroup(replacing: .newItem) {
                Button("새 대화") { model.newChat() }.keyboardShortcut("n")
                Button("중지") { model.stop() }.keyboardShortcut(".")
                Button("질문 입력") { model.focusCount += 1 }.keyboardShortcut("l")
            }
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
