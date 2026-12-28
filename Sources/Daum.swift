import AppKit
import WebKit

/// Daum AI(ai.daum.net)의 진짜 화면. 입력창은 숨기고, 앱의 입력창에서 온 질문을 대신 넣는다.
@MainActor
final class Daum: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    @Published private(set) var note = ""
    @Published private(set) var offline = false      // 화면을 불러오지 못했다
    @Published private(set) var place = ""          // Daum이 아닌 화면이 나와 있을 때 그 주소
    @Published private(set) var working = false      // 보낼 질문이 있거나 답을 받는 중
    @Published private(set) var asked = false        // 이 대화에서 물은 것이 있다
    var busy: Bool { working && !Self.asksPerson.contains { Self.notes[$0] == note } }      // 로그인이나 확인을 기다리는 동안은 쉬는 것과 같다
    let web: WKWebView
    #if STRESS
    static let site = ProcessInfo.processInfo.environment["STRESS_DAUM"] ?? "http://127.0.0.1:9/moai"          // 시험이 실수로 진짜 Daum에 묻지 않게, 정해 주지 않으면 아무 데도 닿지 않는다
    #else
    static let site = "https://ai.daum.net/moai"
    #endif
    static let home = URL(string: site + "?w=ai")!

    @Published private(set) var left = ""           // Daum이 받지 않아 빼고 물은 파일

    private var queue: [Ask] = []
    private var giving: [URL] = []      // 앱이 Daum의 파일 단추를 눌렀다. 고르는 창을 띄우지 않고 이것을 준다
    private var turn = 0                // 보내던 질문을 그만두면 바뀐다
    private var asking = ""             // 지금 보내고 답을 기다리는 질문
    private var since = 0.0             // 화면을 새로 열기 시작한 때. 그 전의 화면에는 묻지 않는다

    override init() {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .default()
        c.preferences.inactiveSchedulingPolicy = .none          // 창이 가려져 있어도 답을 끝까지 받는다
        c.preferences.javaScriptCanOpenWindowsAutomatically = false          // 사람이 누르지 않았는데 페이지가 브라우저를 띄우지 못하게 한다
        // 앱의 다른 칸과 같은 글꼴, 크기, 색으로 보이게 하고 Daum의 입력창은 숨긴다. 로그인 화면은 건드리지 않는다
        let look = "if (location.hostname === '\(Self.home.host!)') {\nconst blank = { symbol: '\(Service.daum.symbolData)', hint: '\(Service.daum.hint)' };\n\(Assets.text("daum.js"))\n}"
        c.userContentController.addUserScript(WKUserScript(source: look, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        web = WKWebView(frame: .zero, configuration: c)
        web.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        super.init()
        web.navigationDelegate = self; web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.unregisterDraggedTypes()          // 놓은 파일은 앱의 입력창이 받는다
    }

    func start() {
        since = Date().timeIntervalSince1970 * 1000 - 200; offline = false
        web.load(URLRequest(url: Self.home))
    }

    func newChat() { queue = []; turn += 1; note = ""; left = ""; asked = false; start() }

    /// Daum의 메뉴를 연다: 지난 대화, 설정, 로그인
    func menu() { web.evaluateJavaScript("document.querySelector('.aio-chat-topbar__btn')?.click()") }

    /// 지금 답을 멈춘다. 줄 선 질문이 있으면 그 질문으로 넘어간다.
    func stop() {
        let it = asking
        Task {
            for _ in 0..<20 {
                let r = await script(Self.stopScript)
                guard it == asking else { return }          // 그사이 다음 질문으로 넘어갔다
                if r == "stopped" { return }
                if r == "uploading" { since = Date().timeIntervalSince1970 * 1000 - 200; web.reload() }          // 다 올라가면 Daum이 스스로 보내 버린다. 화면을 다시 열어 막는다
                if r != "soon" { break }
                try? await Task.sleep(for: .milliseconds(250))          // 막 보냈으면 중지 단추가 조금 뒤에 나온다
            }
            if working, it == asking { turn += 1; note = "" }           // 아직 보내지 못한 질문은 그만둔다
        }
    }
    static let stopScript = """
        const b = document.querySelector('form.aio-chat-composer .moai-composer__send--stop'), s = window.__askAllNext;
        if (b) { b.click(); return 'stopped'; }
        if (document.querySelector('.aio-chat-login-card, .aio-chat-alert__panel')) return 'none';
        const mine = document.querySelectorAll('.aio-chat-msg--user').length;
        if (s && s.clicked && mine === s.mine && document.querySelector('.moai-composer__attachment')) return 'uploading';
        return mine > document.querySelectorAll('.aio-chat-msg--ai').length || (s && s.clicked && mine === s.mine) ? 'soon' : 'none';
        """

    // MARK: 질문

    /// 지금 대화에 이어서 묻는다. 앞 질문이 있으면 차례를 기다린다.
    func ask(_ q: String, files: [URL] = []) {
        queue.append(Ask(q, files)); asked = true
        guard !working else { return }
        working = true
        Task {
            while !queue.isEmpty { await deliver(queue.removeFirst()) }
            working = false
        }
    }

    /// 입력창에 글을 넣고 전송 버튼을 한 번 누른 뒤, 답이 끝날 때까지 지켜본다. 화면이 열리는 중이거나 앞 답변이 남아 있으면 기다린다.
    private func deliver(_ q: Ask) async {
        let id = turn, mark = UUID().uuidString
        let (files, out) = Attach.forDaum(q.files)
        asking = mark; left = Attach.names(out); giving = files
        defer { giving = [] }
        var missing = 0, stuck = 0, retry = false, unattached = false
        if offline || !Self.belongs(web.url) { start() }          // 칸이 다른 화면에 가 있으면 Daum AI로 돌아온다
        while stuck < 40, !offline {
            let r = await script(Self.sendScript, ["text": q.text, "files": files.count, "run": mark, "since": since, "retry": retry, "settle": 5000 * Helper.patience, "home": [Self.home.host!, Self.home.path]])
            guard id == turn else { return }
            let n = Self.notes[r] ?? (r == "answering" && !queue.isEmpty ? "대기 중" : "")
            if note != n { note = n }
            if r == "done" || r == "long" { return }
            if r == "refused" { break }
            if r == "unattached" { unattached = true; break }
            if r == "clicked" || Self.asksPerson.contains(r) { retry = true }      // 그 뒤에 화면이 다시 열리면(로그인, 확인, 새로고침) 질문이 남아 있는지 보고, 없으면 다시 보낸다
            missing = r == "missing" ? missing + 1 : 0
            if missing == 8, !web.isLoading { start() }          // 입력창이 없는 화면이면 새로 연다
            stuck = n.isEmpty && r != "answering" ? stuck + 1 : 0
            try? await Task.sleep(for: .milliseconds(500))
            guard id == turn else { return }
        }
        // 보내지 못했다. Daum의 입력창을 보여 직접 보낼 수 있게 한다
        note = offline ? "연결 안 됨" : unattached ? "파일을 못 붙임" : "못 보냄"
        Log.daum.error("질문을 보내지 못함 (연결 안 됨: \(self.offline))")
        _ = await script("document.documentElement.classList.add('askall-manual'); return ''")
    }
    private static let notes = ["busy": "대기 중", "away": "로그인 중", "login": "로그인 필요", "check": "확인 필요", "long": "5,000자 넘음", "attaching": "파일 붙이는 중", "uploading": "파일 올리는 중"]
    private static let asksPerson = ["away", "login", "check"]           // 사용자가 Daum의 화면에서 직접 해야 하는 일. 대신 누르지 않고 기다린다
    static let sendScript = """
        if (performance.timeOrigin < since) return 'missing';                                          // 새 대화를 열기 전의 화면이다
        if (['accounts.kakao.com', 'logins.daum.net'].includes(location.hostname)) return 'away';
        if (location.hostname && (location.hostname !== home[0] || !location.pathname.startsWith(home[1]))) return 'check';     // 사람인지 묻는 화면 등
        document.documentElement.classList.remove('askall-manual');
        if (document.querySelector('.aio-chat-login-card')) { window.__askAllNext = null; return 'login'; }
        if (document.querySelector('.aio-chat-alert__panel')) { window.__askAllAlert = run; return 'check'; }                  // "추가 확인이 필요합니다" 등
        const t = document.querySelector('textarea.moai-composer__input');
        if (!t) return 'missing';
        if (t.maxLength > 0 && text.length > t.maxLength) return 'long';
        const asked = [...document.querySelectorAll('.aio-chat-msg--user')], mine = asked.length, ai = document.querySelectorAll('.aio-chat-msg--ai').length;
        const s = window.__askAllNext, seen = window.__askAllSeen, now = Date.now();
        if (!seen || seen.mine !== mine) window.__askAllSeen = { mine, at: now };
        // 답하는 중이거나, 질문은 나왔는데 답이 아직 없다. 오류로 답이 없을 수도 있어 30초까지만 기다린다
        const streaming = !!document.querySelector('.aio-chat-msg--ai.is-streaming'), busy = streaming || mine > ai && now - window.__askAllSeen.at < 30000;
        if (s && s.run === run && s.clicked) {
          if (mine === s.mine && files && t.value.trim()) return document.querySelector('.aio-chat-composer__snackbar') || now - s.at > 300000 ? 'refused' : 'uploading';     // 다 올린 뒤에 보낸다. 못 올리면 까닭을 띄운다
          if (mine === s.mine) return t.value.trim() ? 'clicked' : now - s.at < 10000 ? 'answering' : 'refused';               // 눌렀는데 질문이 나타나지 않는다
          if (mine > ai && !streaming && window.__askAllAlert === run) return 'refused';                                       // 확인 창을 그냥 닫았다. 다시 보내면 또 뜬다
          return busy ? 'answering' : 'done';
        }
        const plain = x => x.replace(/\\s+/g, ' ').trim();
        if (retry && mine && (busy || mine <= ai) && plain((asked[mine - 1].querySelector('.aio-chat-msg__bubble') || asked[mine - 1]).innerText) === plain(text)) return busy ? 'answering' : 'done';     // 이미 들어가 있다
        if (busy) return 'busy';
        if (retry && performance.now() < settle) return 'settling';                                                            // 대화를 다시 불러오거나 Daum이 스스로 이어서 답할 틈을 준다
        if (t.disabled || t.readOnly) return 'locked';
        if (!s || s.run !== run) {
          const has = document.querySelectorAll('.moai-composer__attachment').length, a = window.__askAllFiles;
          if (!a || a.run !== run) {
            if (has) { document.querySelector('.moai-composer__attachment-remove')?.click(); return 'waiting'; }               // 앞에 보내지 못한 질문의 파일
            if (files) {
              const i = document.querySelector('input.moai-composer__file-input');
              if (!i) return 'unattached';
              window.__askAllFiles = { run, at: now }; i.click(); return 'attaching';
            }
          } else if (has < files) return now - a.at < 10000 ? 'attaching' : 'unattached';
          Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value').set.call(t, text);
          t.dispatchEvent(new Event('input', { bubbles: true }));
          window.__askAllNext = { run, mine, clicked: false };
          return 'filled';
        }
        const b = document.querySelector('button.moai-composer__send');
        if (!b || b.disabled || t.value.trim() !== text.trim()) return 'waiting';
        s.clicked = true; s.at = now; b.click(); return 'clicked';
        """

    private func script(_ js: String, _ arguments: [String: Any] = [:]) async -> String {
        (try? await web.callAsyncJavaScript(js, arguments: arguments, contentWorld: .page)) as? String ?? "missing"
    }

    // MARK: 화면

    /// 답변 속 링크는 새 창으로 열리게 되어 있다. 새 창 대신 기본 브라우저로 연다.
    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let u = action.request.url { if Self.signsIn(u) { web.load(action.request) } else { Browser.open(u) } }
        return nil
    }

    /// Daum과 로그인 화면만 이 칸에서 연다. 다른 곳으로 가는 링크는 브라우저로 보내 대화가 사라지지 않게 한다. 페이지가 스스로 누른 링크는 열지 않는다.
    func webView(_ w: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let u = action.request.url, action.targetFrame?.isMainFrame ?? true else { return decisionHandler(.allow) }
        let web = ["http", "https", "about", "data", "blob"].contains(u.scheme?.lowercased() ?? "")
        if web, action.targetFrame == nil || action.navigationType != .linkActivated || u.host == Self.home.host || Self.signsIn(u) { return decisionHandler(.allow) }
        if action.navigationType == .linkActivated, action.buttonNumber != 0 { Browser.open(u) }
        decisionHandler(.cancel)
    }
    /// Daum이 아닌 화면이 이 칸에 나와 있으면 어디인지 보인다
    func webView(_ w: WKWebView, didCommit n: WKNavigation!) {
        let u = w.url
        place = u?.host == Self.home.host ? "" : u?.scheme == "https" ? u?.host ?? "" : u?.absoluteString ?? ""
    }

    /// 질문을 넣을 수 있는 화면이거나 로그인하는 중이다.
    private static func belongs(_ u: URL?) -> Bool { u.map { $0.host == home.host && $0.path.hasPrefix(home.path) || signsIn($0) } ?? false }

    /// 로그인 화면. 이 칸에서 로그인해야 이 칸의 Daum에 적용된다.
    private static func signsIn(_ u: URL) -> Bool { ["logins.daum.net", "accounts.kakao.com"].contains(u.host?.lowercased() ?? "") }

    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { if offline { offline = false; if note == "연결 안 됨" { note = "" } } }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) {
        let e = e as NSError
        guard e.domain == NSURLErrorDomain, e.code != NSURLErrorCancelled else { return }      // 다른 주소로 바꿔 연 것은 실패가 아니다
        Log.daum.error("화면을 불러오지 못함: \(e.code)")
        offline = true
    }
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) { Log.daum.error("웹 화면이 꺼져 다시 엶"); w.reload() }

    func webView(_ w: WKWebView, runJavaScriptAlertPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler: @escaping () -> Void) {
        Task { _ = await sheet(m, ["확인"], f); completionHandler() }
    }
    func webView(_ w: WKWebView, runJavaScriptConfirmPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        Task { completionHandler(await sheet(m, ["확인", "취소"], f)) }
    }
    private func sheet(_ message: String, _ buttons: [String], _ from: WKFrameInfo) async -> Bool {
        let host = from.securityOrigin.host
        let a = NSAlert(); a.messageText = host == Self.home.host ? "Daum AI" : host.isEmpty ? "웹 화면의 알림" : host + "의 알림"; a.informativeText = message
        buttons.forEach { a.addButton(withTitle: $0) }
        guard let window = web.window else { return false }
        return await a.beginSheetModal(for: window) == .alertFirstButtonReturn
    }
    func webView(_ w: WKWebView, runOpenPanelWith p: WKOpenPanelParameters, initiatedByFrame f: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        if !giving.isEmpty, f.isMainFrame, f.securityOrigin.host == Self.home.host { completionHandler(giving); return }
        let o = NSOpenPanel(); o.allowsMultipleSelection = p.allowsMultipleSelection; o.canChooseDirectories = p.allowsDirectories
        o.begin { completionHandler($0 == .OK ? o.urls : nil) }
    }
}
