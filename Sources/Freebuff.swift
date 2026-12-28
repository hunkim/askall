import AppKit
import WebKit

/// freebuff에는 대화형 화면만 있다. 진짜 freebuff를 작은 터미널에서 그대로 실행하고, 아래 입력창의 질문을 대신 쳐 넣는다.
/// 터미널은 뒤에 두고, 질문과 답은 freebuff가 저장한 대화(FreebuffChat.swift)를 읽어 다른 칸과 같은 모양으로 보인다.
/// 모델 선택처럼 사람이 골라야 하는 화면이 나오면 터미널을 앞으로 꺼낸다. 상태는 화면에 보이는 문구로 알아본다.
@MainActor
final class Freebuff: NSObject, ObservableObject, WKScriptMessageHandler, WKNavigationDelegate {
    /// taken: 다른 곳에서 쓰는 중, other: 모델 선택이나 글이 들어 있는 입력줄처럼 질문을 받지 않는 화면
    enum State { case off, missing, starting, login, ready, running, taken, other }
    @Published private(set) var state = State.off
    @Published private(set) var note = ""
    @Published private(set) var model = ModelChoice.freebuff() ?? ""
    @Published private(set) var asked = false
    @Published private(set) var talk = FreebuffChat.Talk()          // 저장된 대화에서 읽은 질문과 답
    @Published private(set) var sent: Sent?                         // 보냈지만 아직 대화에 적히지 않은 질문
    @Published private(set) var queue: [Ask] = []
    @Published private var unsent: Ask?                          // 보내기 전에 중지한 질문. 다음 질문이 나갈 때까지 보여 준다
    @Published private(set) var ads: [Ad] = []
    @Published private(set) var shown = false                       // 터미널이 앞에 나와 있다
    @Published private(set) var installer: String?                  // freebuff가 없을 때 설치할 명령. npm도 없으면 nil
    @Published private(set) var agreed = known                      // freebuff는 묻지 않고 명령을 실행한다. 처음 한 번은 그것을 알리고 사용자가 켠다
    var left: () -> Void = {}                                       // 터미널이 들어가 글자를 칠 곳이 없어졌다

    struct Sent: Equatable { let question: String, given: [URL]; var status = thinking, failed = false }
    nonisolated private static let thinking = "생각하는 중…"
    private static let notSent = "보내지 않았습니다"

    let view: WKWebView
    private var pty: PTY?, size = (cols: 80, rows: 40)
    private var sending = false
    private var run = 0                      // 중지하거나 새 대화를 시작하면 보내던 질문은 버린다
    private var clearing = false             // 새 대화로 비우는 중. 끝난 뒤에 다음 질문을 보낸다
    private var talked = false               // 이 대화에서 묻고 답한 것이 있다. 꺼지면 이어받아 켠다
    private var closing: Task<Void, Never>?  // 앱이 끄는 중이다. 그사이 온 질문은 다시 켜서 보낸다
    private var stuck = false                // 보내지 못한 질문이 입력줄에 남아 있다
    private var halted = false               // 이번 질문을 멈추는 Esc를 이미 보냈다
    private var renewed = false              // 이번 질문을 보내려고 반납된 세션을 새로 열었다
    private var screen = "", launched = Date()
    private var opened = false, stray = false          // 터미널을 사용자가 꺼냈다, 사람이 볼 화면이라 저절로 나왔다
    private var began = Date(), finished = Date()      // 이번 질문을 보낸 때와 답이 끝난 때
    private var unsettled = false                      // 끝난 답의 시간과 파일을 아직 적어 두지 않았다. 그다음에 줄 선 질문을 보낸다
    private var file: URL?, stamp: Date?               // 이번 질문이 적힌 대화 파일과, 읽은 것이 고쳐진 때
    private var reader: Task<Void, Never>?, chats = 0  // chats: 새 대화를 시작하면 늘어난다
    @Published private var extra: [String: (elapsed: Double?, files: [URL])] = [:]           // 답마다 걸린 시간과 만든 파일

    override init() {
        let c = WKWebViewConfiguration()
        c.preferences.inactiveSchedulingPolicy = .none          // 창이 가려져 있어도 화면을 계속 읽는다
        view = WKWebView(frame: .zero, configuration: c)
        super.init()
        view.navigationDelegate = self
        view.unregisterDraggedTypes()          // 놓은 파일은 앱의 입력창이 받는다
        view.configuration.userContentController.add(Relay(self), name: "tty")
    }

    /// WKUserContentController가 이 객체를 붙잡지 않게 한다
    private final class Relay: NSObject, WKScriptMessageHandler {
        weak var to: Freebuff?
        init(_ t: Freebuff) { to = t }
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { to?.userContentController(c, didReceive: m) }
    }

    /// 켜면 작업 폴더가 생기므로, 폴더가 있으면 전에 켠 적이 있다
    private static var known: Bool {
        #if STRESS
        if ProcessInfo.processInfo.environment["STRESS_FIRST"] == nil { return true }
        #endif
        return FileManager.default.fileExists(atPath: WorkDir.root.appendingPathComponent(Service.freebuff.name).path)
    }
    func agree() { agreed = true; start() }

    private static let page = Assets.folder?.appendingPathComponent("terminal.html")

    func start() {
        if state == .missing { Task { await check() }; return }
        guard state == .off, let page = Self.page else { return }
        change(.starting)
        view.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())       // 다 열리면 open이 온다
    }

    /// 없던 freebuff를 그사이 설치했는지 본다. 찾으면 켜고, 찾지 못하면 화면을 그대로 둔다.
    func check() async {
        guard state == .missing else { return }
        let env = await LoginShell.environment(again: true)
        guard state == .missing, find(in: env) != nil else { return }
        change(.off); start()
    }

    /// freebuff를 찾는다. 없으면 설치할 명령을 정해 둔다.
    private func find(in env: [String: String]) -> String? {
        var program = LoginShell.find("freebuff", in: env)
        #if STRESS
        program = ProcessInfo.processInfo.environment["STRESS_FREEBUFF"] ?? program
        if program?.hasPrefix("/없는") == true { program = nil }
        #endif
        if program == nil { installer = Self.installer(in: env) }
        return program
    }

    /// 공식 Node.js 설치 파일로 깔면 npm의 폴더가 관리자 것이라 `npm install -g`가 권한 오류로 끝난다. 그때는 이 계정의 폴더에 설치한다. 앱은 거기서도 찾는다.
    static func installer(in env: [String: String]) -> String? {
        guard let npm = LoginShell.find("npm", in: env) else { return nil }
        let folder = URL(fileURLWithPath: npm).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("lib/node_modules").path, disk = FileManager.default
        return "npm install -g " + (disk.fileExists(atPath: folder) && !disk.isWritableFile(atPath: folder) ? "--prefix ~/.local " : "") + "freebuff"
    }

    // MARK: 질문

    /// 입력을 받을 수 있을 때 차례로 보낸다. 로그인 전이면 로그인한 뒤에 나가고, 꺼져 있으면 켜서 보낸다.
    func ask(_ text: String, files: [URL] = []) {
        guard state != .missing else { return }
        asked = true; opened = false; queue.append(Ask(text, files)); front()
        if stuck { stuck = false; if state == .other { pty?.write(Self.interrupt) } }        // 남은 글을 지워 다음 질문을 막지 않게 한다
        if agreed { start() }
        pump()
    }

    /// 로그인 화면에서 Enter를 대신 누른다. 브라우저가 열리고 로그인은 사용자가 직접 한다.
    func signIn() { if state == .login { pty?.write("\r") } }

    /// 다른 곳에서 쓰던 세션을 여기로 가져온다. 그쪽은 끊기므로 사용자가 누를 때만 한다.
    func takeOver() { if state == .taken { pty?.write("\r") } }

    /// 가져오지 않는다. 입력줄에 되돌아온 질문은 지워서 다음 질문을 막지 않게 한다.
    func giveUp() {
        guard state == .taken || held else { return }
        queue = []; sent?.status = Self.notSent; back()
    }
    private func back() {
        guard state == .taken || held else { return }
        pty?.write("\u{1b}")
        Task { try? await Task.sleep(for: .milliseconds(500)); if state == .other { pty?.write(Self.interrupt) } }
    }

    /// 지금 답을 멈춘다. 줄 선 질문이 있으면 그 질문으로 넘어간다.
    func stop() {
        run += 1
        if state == .running { halt() }
        else if sent == nil, early, !queue.isEmpty { unsent = queue.removeFirst() }          // 켜지거나 앞 답이 정리되기를 기다리던 질문이다
        else { giveUp() }
        refreshNote()
    }
    private func halt() { halted = true; pty?.write("\u{1b}") }

    func newChat() {
        let had = talked || sending || state == .taken || held
        run += 1; queue = []; unsent = nil; asked = false; talked = false
        chats += 1; reader?.cancel(); reader = nil; talk = .init(); sent = nil; extra = [:]; opened = false; unsettled = false
        refreshNote(); front()
        guard had, !clearing, pty != nil else { return }
        clearing = true
        Task {
            if let closing { await closing.value }          // 쉬러 가던 중이다. 다시 켜면 새 대화다
            else {
                if state == .running { halt() } else { back() }          // 그사이 줄 선 새 질문은 버리지 않는다
                for _ in 0..<50 where state != .ready || sending { try? await Task.sleep(for: .milliseconds(100)) }
                if state == .ready {
                    pty?.write("/new"); try? await Task.sleep(for: .milliseconds(400))
                    pty?.write("\r"); try? await Task.sleep(for: .milliseconds(800))
                } else if pty != nil { talked = false; await shut(); start() }        // 입력줄이 막혀 있으면 새로 켠다
            }
            clearing = false; pump()
        }
    }

    /// 입력을 받을 수 있는 화면이면 맨 앞 질문을 붙여 넣고 Enter를 누른다. 붙여넣기로 넣어야 줄바꿈이 전송으로 바뀌지 않는다.
    private func pump() {
        refreshNote()
        guard state == .ready, !sending, !clearing, closing == nil, !queue.isEmpty, !unsettled || Date().timeIntervalSince(finished) > 1.5 else { return }
        sending = true
        let asked = queue.removeFirst(), files = Attach.give(asked.files, to: .freebuff), q = Self.asQuestion(asked.text, files.map(Attach.path)), id = run, p = pty
        sent = Sent(question: asked.text, given: files); began = Date(); halted = false; renewed = false
        refreshNote(); follow()
        Task {
            pty?.write("\u{1b}[200~" + q + "\u{1b}[201~")
            // 글이 입력줄에 다 나타난 뒤에 누른다. 2,000자가 넘으면 freebuff가 첨부로 바꾸고 입력줄은 비워 두므로 시간으로 기다린다.
            if q.utf16.count > 2000 { try? await Task.sleep(for: .milliseconds(700)) }
            else { for _ in 0..<40 where state == .ready { try? await Task.sleep(for: .milliseconds(50)) } }
            try? await Task.sleep(for: .milliseconds(150))
            guard p === pty else { return }                 // 그사이 꺼졌다. 다시 켜서 보내는 질문을 건드리지 않는다
            let go = id == run
            if !go { sent?.status = FreebuffChat.stopped }
            pty?.write(go ? "\r" : Self.interrupt)          // 그사이 중지했으면 입력줄을 비운다
            for _ in 0..<15 where p === pty && state != .running && state != .taken { try? await Task.sleep(for: .milliseconds(100)) }
            guard p === pty else { return }
            if go, id != run, !halted, state == .running { halt() }        // 누르자마자 중지했다
            sending = false; pump()
            try? await Task.sleep(for: .seconds(2))
            await settle()
            guard p === pty, id == run, !sending, state == .other else { return }
            if drafted(q) { stuck = true; sent?.status = "질문이 freebuff의 입력줄에 남아 있습니다"; sent?.failed = true; refreshNote(); Log.freebuff.error("질문이 입력줄에 남아 있음") }
            stray = true; front()
        }
    }

    /// freebuff는 !로 시작하는 글을 셸 명령으로, /로 시작하거나 exit 같은 한 단어를 자기 명령으로 실행한다. 질문은 언제나 질문으로 들어가게 한다.
    /// 끝의 빈칸은 @ 추천 목록이 Enter를 가로채지 않게 한다. freebuff가 보낼 때 지운다.
    nonisolated static func asQuestion(_ q: String, _ files: [String] = []) -> String {
        // U+FEFF는 freebuff가 빈칸으로 보고 지운다. 그대로 두면 그 뒤에 숨은 !를 놓친다
        let kept = q.unicodeScalars.filter { $0 == "\n" || $0 == "\t" || !($0.value < 32 || (0x7f...0x9f).contains($0.value) || $0.value == 0xFEFF) }
        let s = String(String.UnicodeScalarView(kept)).trimmingCharacters(in: .whitespacesAndNewlines)
        let first = s.unicodeScalars.first { ![.control, .format, .spaceSeparator, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory) }
        let command = first == "!" || first == "/" || s.range(of: "^[A-Za-z-]+$", options: .regularExpression) != nil
        return Attach.listed((command ? mark : "") + s, files) + " "          // 따옴표 안에 적힌 그림의 위치는 freebuff가 알아보고 모델에 보여 준다
    }
    nonisolated private static let mark = "질문: "
    /// 저장된 질문에서 앱이 붙인 말을 뗀다
    nonisolated static func asAsked(_ sent: String) -> String {
        let q = sent.trimmingCharacters(in: .whitespacesAndNewlines)
        let bare = String(q.dropFirst(mark.count))
        return q.hasPrefix(mark) && asQuestion(bare) == q + " " ? bare : q
    }

    /// 보낸 질문이 아직 입력줄에 남아 있나
    private func drafted(_ q: String) -> Bool {
        let end = FreebuffChat.squeeze(String(q.suffix(12)))
        return !end.isEmpty && FreebuffChat.squeeze(screen.components(separatedBy: "\n").suffix(12).joined()).contains(end)
    }

    private static let interrupt = "\u{03}"          // Ctrl-C

    // MARK: 대화

    /// 화면에 보일 질문과 답. 마지막이 지금 것이다.
    var turns: [AgentEngine.Turn] {
        var t = talk.turns
        for i in t.indices { if let e = extra[t[i].id] { t[i].elapsed = e.elapsed; t[i].files = e.files } }
        if let sent { t.append(.init(id: "sent", question: sent.question, given: sent.given, status: state == .taken && busy ? "" : sent.status, failed: sent.failed)) }
        else if early, let q = queue.first { t.append(.init(id: "sent", question: q.text, given: q.files, status: Self.thinking)) }
        else if let unsent { t.append(.init(id: "sent", question: unsent.text, given: unsent.files, status: Self.notSent)) }
        else if busy, let i = t.indices.last { t[i].status = t[i].tools.contains { $0.status == "in_progress" } ? "도구 사용 중…" : Self.thinking }
        return t
    }
    /// 앞 답이 끝나거나 로그인하기를 기다리는 질문
    var waiting: [Ask] { sent == nil && early ? Array(queue.dropFirst()) : queue }
    private var early: Bool { state != .login && state != .running && !sending }          // 켜지는 중이라 곧 보낼 질문이다
    var busy: Bool { state == .running || sent?.status == Self.thinking || (sent == nil && early && !queue.isEmpty) }
    func drop(_ i: Int) { let at = i + queue.count - waiting.count; if queue.indices.contains(at) { queue.remove(at: at); refreshNote() } }

    /// 답이 끝날 때까지 대화 파일을 따라 읽는다. 끝난 뒤에도 마지막으로 적는 것까지 잠시 더 읽는다.
    private func follow() {
        file = nil; stamp = nil
        guard reader == nil else { return }
        let n = chats
        reader = Task {
            var calm = 0.0
            while n == chats, !Task.isCancelled {
                await load(); pump()
                calm = state == .running || sending ? 0 : calm + 0.25
                if calm > (sent == nil && talk.done ? 1 : 6) { break }
                try? await Task.sleep(for: .milliseconds(250))
            }
            guard n == chats, !Task.isCancelled else { return }
            reader = nil; unsettled = false
            if state == .ready, sent?.status == Self.thinking {         // 저장된 대화에서 찾지 못했다. 터미널에는 있다
                Log.freebuff.error("답을 읽지 못해 터미널을 보임")
                sent?.status = "답을 여기로 옮기지 못했습니다. freebuff 화면에서 볼 수 있습니다."; stray = true; front()
            } else if state == .ready, sent == nil { cutOff(FreebuffChat.unfinished) }          // 답 없이 끝났다
            pump()
        }
    }

    private func load() async {
        let n = chats, old = file, seen = stamp, from = began.addingTimeInterval(-1)
        let ask = sent?.question, last = talk.turns.last?.id
        let got = await Task.detached(priority: .userInitiated) { () -> (URL, Date, FreebuffChat.Talk)? in
            guard let u = old ?? FreebuffChat.find(ask.map { Self.asAsked(Self.asQuestion($0)) }, after: last, since: from), let at = FreebuffChat.changed(u), at != seen, let talk = FreebuffChat.read(u) else { return nil }
            return (u, at, talk)
        }.value
        guard n == chats else { return }
        if let (u, at, new) = got, ask == sent?.question {
            file = u; stamp = at; sent = nil
            if new != talk { talk = new; if pty == nil { cutOff(Self.gone) } }
        }
        guard state != .running, !sending, sent == nil, file != nil, talk.done, let t = talk.turns.last, extra[t.id] == nil else { return }
        unsettled = false
        extra[t.id] = (t.failed || t.status == FreebuffChat.stopped ? nil : finished.timeIntervalSince(began), [])
        let text = ([t.answer] + t.tools.map(\.title)).joined(separator: "\n"), since = began
        Task {
            let found = await MadeFiles.find(in: text, since: since, workDir: WorkDir.of(.freebuff))
            if n == chats, !found.isEmpty { extra[t.id]?.files = found }
        }
    }

    // MARK: 터미널 꺼내기

    func toggle() { opened = !shown; stray = false; front(typing: opened) }

    /// 뒤에 있을 때는 글자를 받지 않게 한다. 보이지 않는 freebuff에 무언가를 치게 되면 안 된다.
    private func front(typing: Bool = false) {
        let on = opened || stray
        view.evaluateJavaScript("show(\(on), \(typing))")
        guard on != shown else { return }
        shown = on
        if typing { view.window?.makeFirstResponder(view) }
        if !on, let r = view.window?.firstResponder as? NSView, r.isDescendant(of: view) { left() }
    }

    /// freebuff가 띄운 광고. 글과 자리는 터미널에 있는 그대로다.
    struct Ad: Codable, Equatable {
        struct Piece: Codable, Equatable {
            let x: Int, y: Int, t: String, look: Int, right: Bool
            var bold: Bool { look & 1 != 0 }
            var link: Bool { look & 2 != 0 }
            var button: Bool { look & 4 != 0 }
        }
        let rows: [[Piece]]
        let offer: Bool          // 광고주의 작업을 내 폴더에서 돌리겠다는 제안
    }
    /// 광고의 그 자리를 누른다. 여는 것도 세는 것도 freebuff가 한다. 제안은 파일을 고칠 수 있으므로 누르지 않고 freebuff 화면을 꺼내, 거기서 읽고 정하게 한다.
    func press(_ p: Ad.Piece, of ad: Ad) {
        if ad.offer { if !shown { toggle() } }
        else { view.callAsyncJavaScript("press(x, y, t)", arguments: ["x": p.x, "y": p.y, "t": p.t], in: nil, in: .page) }
    }

    // MARK: 상태

    private func refreshNote() {
        let n: String
        switch state {
        case .login: n = "로그인 필요"
        case .taken: n = "확인 필요"
        case .off, .missing: n = ""
        default: n = stuck ? "못 보냄" : queue.isEmpty ? "" : "대기 중"
        }
        if n != note { note = n }
    }

    private func change(_ s: State) {
        guard s != state else { return }
        Log.freebuff.info("\(String(describing: self.state), privacy: .public) → \(String(describing: s), privacy: .public)")
        if state == .running { finished = Date(); unsettled = reader != nil }
        state = s; stray = false
        refreshNote(); front()
        // 모델 선택처럼 사람이 골라야 하는 화면이 계속 떠 있으면 터미널을 꺼낸다. 질문을 넣는 동안에도 잠깐 이 상태가 된다
        guard s == .other else { return }
        Task { try? await Task.sleep(for: .seconds(1.5)); await settle(); if state == .other, !sending, !clearing { stray = true; front() } }
    }

    /// 화면 아래쪽(입력줄이 있는 곳)의 문구로 상태를 알아본다. 답변에 같은 문구가 나와도 헷갈리지 않게 가장 아래의 것을 본다.
    static func state(of text: String) -> State {
        let lines = text.components(separatedBy: "\n"), end = lines.lastIndex { !$0.allSatisfy(\.isWhitespace) } ?? -1
        let bottom = lines[...end].suffix(20).joined(separator: "\n")
        if FreebuffChat.squeeze(bottom).contains("Enter:takeover") { return .taken }
        let ready = bottom.range(of: "Enter a coding task", options: .backwards), running = bottom.range(of: "Add to the current task", options: .backwards)
        if let ready { return running.map { $0.lowerBound > ready.lowerBound } == true ? .running : .ready }
        if running != nil { return .running }
        return text.contains("Press ENTER to login") ? .login : .other
    }

    /// 세션을 여는 동안 freebuff가 질문을 붙들고 보이는 카드
    private var held: Bool { state == .other && Self.card(screen, "Esc:backtodraft") }
    /// 세션을 여는 중이면 다 열릴 때까지 기다린다. 사람이 볼 화면이 아니다.
    private func settle() async { for _ in 0..<60 where state == .other && Self.card(screen, "Yourmessageissaved") { try? await Task.sleep(for: .milliseconds(500)) } }
    static func card(_ screen: String, _ words: String) -> Bool {
        FreebuffChat.squeeze(screen.components(separatedBy: "\n").filter { !$0.allSatisfy(\.isWhitespace) }.suffix(12).joined()).contains(words)
    }
    /// 오래 쉬거나 다른 곳의 freebuff를 끄면 세션이 반납된다. 그 뒤에 물으면 freebuff가 다시 시도할지 묻는다. 방금 앱에서 보낸 질문이면 Enter를 한 번 눌러 새 세션으로 보낸다.
    /// 다른 곳에서 쓰는 중이면 이 화면 대신 가져올지 묻는 화면이 나오고, 그것은 사용자가 정한다.
    private func renew() {
        guard !renewed, sent?.status == Self.thinking, Self.card(screen, "Thissessionwasreleased"), Self.card(screen, "Enter:retry") else { return }
        renewed = true; Log.freebuff.info("반납된 세션을 새로 엶"); pty?.write("\r")
    }

    private func read(_ text: String) {
        guard pty != nil else { return }
        screen = text; renew()
        let now = Self.state(of: text)
        guard now != state, now != .other || state != .starting || Date().timeIntervalSince(launched) > 4 else { return }        // 켜지는 동안의 화면은 넘긴다
        if now == .ready || now == .running { stuck = false }
        if now == .ready || now == .running, let m = ModelChoice.freebuff(), m != model { model = m }
        if now == .running, !clearing {
            asked = true; talked = true; unsent = nil
            if sent?.failed == false { sent?.status = Self.thinking }
            if !sending { if sent == nil { began = Date() }; follow() }          // 터미널에서 직접 물었거나, 기다리던 질문이 이제 나갔다
        }
        change(now)
        pump()
    }

    // MARK: 터미널

    /// 여기서 온 글자는 freebuff에 그대로 들어간다. 앱에 든 터미널 파일이 보낸 것만 받고, 다른 화면은 열지 않는다.
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        guard m.frameInfo.isMainFrame, Self.isPage(m.frameInfo.request.url), let d = m.body as? [String: Any], let k = d["k"] as? String else { return }
        switch k {
        case "open", "size":
            guard let s = d["v"] as? [Int], s.count == 2 else { return }
            size = (s[0], s[1])
            if k == "open" {
                front()
                if NSWorkspace.shared.isVoiceOverEnabled { view.evaluateJavaScript("term.options.screenReaderMode = true") }
                Task { await launch() }
            } else { pty?.resize(size.cols, size.rows) }
        case "in": if let s = d["v"] as? String { pty?.write(s) }
        case "screen": if let s = d["v"] as? String { read(s) }
        case "ads": if let s = d["v"] as? String, let a = try? JSONDecoder().decode([Ad].self, from: Data(s.utf8)), a != ads { ads = a }
        case "link": if let s = d["v"] as? String, let u = URL(string: s) { Browser.open(u) }
        default: break
        }
    }

    func webView(_ w: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(Self.isPage(action.request.url) ? .allow : .cancel)
    }
    private static func isPage(_ u: URL?) -> Bool { u != nil && u?.standardizedFileURL.path == page?.standardizedFileURL.path && u?.isFileURL == true }

    private func launch() async {
        guard pty == nil else { return }
        var env = await LoginShell.environment()
        guard state == .starting, pty == nil else { return }
        let program = find(in: env)
        env["TERM"] = "xterm-256color"; env["COLORTERM"] = "truecolor"
        if env["LANG"] == nil { env["LANG"] = "ko_KR.UTF-8" }
        guard let program else { queue = []; asked = false; return change(.missing) }
        guard agreed else { return change(.off) }
        launched = Date()
        pty = PTY(program, ["freebuff"] + (talked ? ["--continue"] : []), env: env, cwd: WorkDir.of(.freebuff).path, cols: size.cols, rows: size.rows,
            output: { [weak self] d in self?.view.evaluateJavaScript("feed('\(d.base64EncodedString())')") },
            ended: { [weak self] in self?.ended() })
        if pty == nil { return change(.off) }
        Task { try? await Task.sleep(for: .seconds(4.2)); if state == .starting, !screen.isEmpty { read(screen) } }
    }

    private func ended() {
        pty = nil; sending = false; stuck = false; run += 1; ads = []; screen = ""; unsettled = false
        if closing == nil { queue = [] }
        cutOff(Self.gone); change(.off)
        if !queue.isEmpty { start() }
    }

    /// 하는 일이 없으면 끈다. 대화는 저장되어 있어 다시 켜면 이어진다. 아직 일하는 중이거나 로그인을 기다리면 false.
    func rest() async -> Bool {
        guard !busy, queue.isEmpty, !sending, !clearing, !unsettled, ![.starting, .login].contains(state) else { return false }
        await shut(); return true
    }

    private static let gone = "freebuff가 꺼졌습니다"
    /// 끝나지 않은 답에 까닭을 적는다
    private func cutOff(_ why: String) {
        if sent?.status == Self.thinking { sent?.status = why; sent?.failed = true }
        if !talk.done, let i = talk.turns.indices.last { talk.turns[i].status = why; talk.turns[i].failed = true; talk.done = true }
    }

    /// 화면을 그리던 프로세스가 죽으면 터미널 내용도 사라진다. 다시 켜서 대화를 이어받는다.
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) {
        Log.freebuff.error("터미널 화면이 꺼져 다시 켬")
        Task { await shut(); start() }
    }

    /// 앱을 끝낼 때. 줄 선 질문은 버리고, 그사이 다시 켜졌으면 그것도 끈다.
    func close() async {
        queue = []; await shut()
        if pty != nil { await shut() }
    }

    /// 끌 때까지 기다린다. 끄는 일은 따로 돌려서, 기다리던 쪽이 그만두어도 끝까지 한다. 이미 끄는 중이면 그것을 함께 기다린다.
    private func shut() async {
        run += 1
        guard let p = pty else { if state == .starting { change(.off) }; return }
        let t = closing ?? Task { await end(p); closing = nil; pump() }
        closing = t; await t.value
    }

    /// 사람이 끄듯 Ctrl-C로 끝낸다. 그래야 freebuff가 쓰던 세션을 반납해 남은 시간이 줄지 않는다. 안 끝나면 강제로 끝낸다.
    private func end(_ p: PTY) async {
        func gone(_ seconds: Double) async -> Bool {
            for _ in 0..<Int(seconds * 20) where p.alive { try? await Task.sleep(for: .milliseconds(50)) }
            return !p.alive
        }
        if state == .running { p.write("\u{1b}"); _ = await gone(0.3) }
        for _ in 0..<2 {                    // 입력줄에 글이 있으면 첫 번째 Ctrl-C는 글만 지운다
            p.write(Self.interrupt); if await gone(0.25) { return }
            p.write(Self.interrupt); if await gone(1.5) { return }
        }
        Log.freebuff.error("스스로 끝나지 않아 강제로 끔")
        p.send(signal: SIGHUP); p.send(signal: SIGTERM); if await gone(0.5) { return }
        p.send(signal: SIGKILL); _ = await gone(0.5)
    }
}
