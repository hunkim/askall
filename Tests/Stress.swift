// 진짜 프로그램과 계정으로 하는 시험. 앱의 실제 화면(ContentView)과 모델을 그대로 쓴다. 자동 시험은 Checks.swift에 있다.
//   stress <questions.json> <out.jsonl> <묶음번호> <묶음수> [id,id,...]   질문을 차례로 보내고 결과를 JSONL로 남긴다
//   stress --talk solar|hermes    이어서 묻기 (기억, 중간에 끼어들기, 연결이 끊긴 뒤, 새 대화)
//   stress --quit solar|hermes    긴 명령을 실행하는 중에 앱을 닫기
//   STRESS_DAUM=https://ai.daum.net/moai stress --daum      진짜 ai.daum.net에 짧은 질문 다섯 개. 이 주소를 정해 줄 때만 진짜 Daum에 닿는다
//   stress --freebuff             진짜 freebuff에 질문 세 개. 앱에 보이는 대화를 적는다 (다른 곳에서 쓰는 중이면 가져오지 않는다)
//   stress --files solar|hermes <질문> <파일> ...     파일을 붙여 묻고 답을 적는다
//   stress --signin               SolarWorks 로그인 코드가 나오는지만 보고 취소한다
import SwiftUI
import WebKit

@main @MainActor
struct Stress {
    static var window: NSWindow!
    static var denied: [String: [String]] = [:]
    /// 테스트는 승인 요청을 기록만 하고 모두 거절한다 (STRESS_ALLOW=1이면 허용)
    static func denyAll(_ model: AskModel) async {
        for e in [model.solar, model.hermes] { for p in e.permissions {
            denied[e.kind == .solar ? "solar" : "hermes", default: []].append(p.title + " | " + p.what.detail.prefix(200) + " | " + p.options.map(\.name).joined(separator: "/"))
            if let hold = ProcessInfo.processInfo.environment["STRESS_HOLD"] { try? await Task.sleep(for: .seconds(Double(hold)!)) }
            e.reply(p, option: p.options.first { $0.kind == (ProcessInfo.processInfo.environment["STRESS_ALLOW"] == "1" ? "allow_once" : "reject_once") }?.id)
        } }
    }
    static func main() {
        signal(SIGPIPE, SIG_IGN)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)          // 사용 중인 창의 포커스를 뺏지 않는다
        window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 1280, height: 780), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Ask All Stress"
        window.orderBack(nil)
        Task {
            let a = CommandLine.arguments
            if a[1] == "--check" { exit(await Checks.run(a[2], window)) }
            let model = AskModel()
            window.contentView = NSHostingView(rootView: ContentView(model: model, updater: Updater { false }))
            switch a[1] {
            case "--signin":
                model.solar.signIn(); try? await Task.sleep(for: .seconds(9)); print("코드:", model.solar.signInCode == nil ? "없음" : "나옴", "|", model.solar.status)
                model.solar.cancelSignIn(); try? await Task.sleep(for: .seconds(1)); print("취소 뒤:", model.solar.signingIn, model.solar.signInCode ?? "없음", "|", model.solar.status)
            case "--talk": await talk(a[2] == "solar" ? model.solar : model.hermes, model)
            case "--files":
                let e = a[2] == "solar" ? model.solar : model.hermes, u = a.dropFirst(4).compactMap { try? Attach.copy(URL(fileURLWithPath: $0)).get() }
                e.ask(a[3], files: Array(u)); let t0 = Date()
                while e.phase == .running, Date().timeIntervalSince(t0) < 150 { try? await Task.sleep(for: .milliseconds(300)); await denyAll(model) }
                print("[\(a[2])] \(u.map(\.lastPathComponent)) \(e.phase) \(Int(Date().timeIntervalSince(t0)))초 \(e.model) \(e.status)\n도구: \(e.tools.map(\.title))\n승인: \(denied)\n만든 파일: \(e.files.map(\.lastPathComponent))\n답: \(e.answer)")
            case "--quit": await quitTalk(a[2] == "solar" ? model.solar : model.hermes, a[2] == "solar" ? 3217 : 97)
            case "--freebuff": await freebuff(model.freebuff)
            case "--daum": await daumTalk(model.daum)
            default: await run(model, a)
            }
            await model.close(); exit(0)
        }
        app.run()
    }

    static func pressReturn(_ keys: NSEvent.ModifierFlags = [], in w: NSWindow? = nil) { press("\r", 36, keys, in: w) }
    static func press(_ s: String, _ code: UInt16, _ keys: NSEvent.ModifierFlags = [], in w: NSWindow? = nil) {
        for t in [NSEvent.EventType.keyDown, .keyUp] {
            let e = NSEvent.keyEvent(with: t, location: .zero, modifierFlags: keys, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: (w ?? window).windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code)!
            if let w { w.sendEvent(e) } else { NSApplication.shared.postEvent(e, atStart: false) }          // 초점이 없는 창에는 직접 준다
        }
    }
    /// 안내 글로 입력창을 찾는다. 그냥 부르면 모두에게 묻는 맨 아래 입력창이다.
    static func find(_ v: NSView, _ hint: String = "한번에 물어 보세요|모두에 이어서") -> NSView? {
        if v is WKWebView { return nil }
        if let t = v as? NSTextField, t.isEditable, (t.placeholderString ?? t.placeholderAttributedString?.string ?? "").range(of: hint, options: .regularExpression) != nil { return t }
        for s in v.subviews { if let f = find(s, hint) { return f } }
        return nil
    }
    /// 위쪽 입력창에 글을 넣고 진짜 엔터 키 이벤트를 보낸다. 안 되면 버튼과 같은 send()로 보내고 false.
    static let services = Set((ProcessInfo.processInfo.environment["STRESS_ONLY"] ?? "solar,hermes,daum").split(separator: ",").map(String.init))
    static func submit(_ model: AskModel, _ q: String) async -> Bool {
        denied = [:]
        if services.count < 3 {     // 한도가 있는 서비스에는 보내지 않는다
            if services.contains("solar") { model.solar.ask(q, fresh: true) }
            if services.contains("hermes") { model.hermes.ask(q, fresh: true) }
            return true
        }
        model.newChat(); model.draft = q
        try? await Task.sleep(for: .milliseconds(300))
        if let f = find(window.contentView!) { window.makeFirstResponder(f) }
        try? await Task.sleep(for: .milliseconds(100))
        pressReturn()
        try? await Task.sleep(for: .milliseconds(300))
        if model.draft.isEmpty { return true }
        model.draft = q; model.send(); return false
    }

    static let probe = """
    (() => { const txt=n=>{let s=''; if(n.shadowRoot)s+=txt(n.shadowRoot); for(const c of n.childNodes){ if(c.nodeType===3)s+=c.data; else if(!/STYLE|SCRIPT/.test(c.nodeName))s+=txt(c) } return s};
      const u=[...document.querySelectorAll('.aio-chat-msg--user')], a=[...document.querySelectorAll('.aio-chat-msg--ai')], l=a[a.length-1];
      return JSON.stringify({users:u.length, asked:u.length?u[0].innerText.trim():'', done:!!l && !l.classList.contains('is-streaming') && !!l.querySelector('.moai-answer-actions'),
        answer:l?(txt(l.querySelector('.moai-chat-answer-body')||l).replace(/\\s+/g,' ').trim()):'', left:(document.querySelector('textarea.moai-composer__input')||{}).value||'', page:document.body.innerText.slice(-300)}) })()
    """
    static func daum(_ model: AskModel) async -> [String: Any] {
        guard let s = (try? await model.daum.web.evaluateJavaScript(probe)) as? String,
              let o = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any] else { return [:] }
        return o
    }
    static let pace = Double(ProcessInfo.processInfo.environment["STRESS_PACE"] ?? "") ?? 0
    static func squash(_ s: String) -> String { s.filter { !$0.isWhitespace } }

    static func run(_ model: AskModel, _ a: [String]) async {
        let all = try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: a[1]))) as! [[String: Any]]
        let n = Int(a[3])!, of = Int(a[4])!
        let only = a.count > 5 ? Set(a[5].split(separator: ",").compactMap { Int($0) }) : nil
        FileManager.default.createFile(atPath: a[2], contents: nil)
        let out = FileHandle(forWritingAtPath: a[2])!
        try? await Task.sleep(for: .seconds(2))
        for item in all.filter({ only?.contains($0["id"] as! Int) ?? true }).enumerated().filter({ $0.offset % of == n }).map(\.element) {
            let q = item["q"] as! String
            var t0 = Date(), enter = true, d: [String: Any] = [:], daumSecs: Double?, limited = 0
            while true {
            if let first = item["first"] as? String { _ = await submit(model, first); try? await Task.sleep(for: .seconds(3)) }
            t0 = Date()
            enter = await submit(model, q)
            while Date().timeIntervalSince(t0) < 120 {
                try? await Task.sleep(for: .milliseconds(500))
                await denyAll(model)
                if daumSecs == nil, services.contains("daum") {
                    d = await daum(model)
                    if d["done"] as? Bool == true, squash(d["asked"] as? String ?? "") == squash(q) { daumSecs = Date().timeIntervalSince(t0) }
                }
                if daumSecs != nil || !services.contains("daum"), model.solar.phase != .running, model.hermes.phase != .running { break }
            }
            // STRESS_PACE=초: 모델 호출 한 번에 그만큼 시간을 쓰도록 쉰다. 그래도 요청 제한에 걸리면 90초 뒤 한 번만 다시 보낸다.
            guard pace > 0 else { break }
            if (model.hermes.status + model.hermes.answer).range(of: "exceeded the rate limit|rate-limited every", options: .regularExpression) != nil {
                limited += 1
                if limited < 2 { try? await Task.sleep(for: .seconds(90)); continue }
            } else {
                let calls = Double(model.hermes.tools.count + (item["first"] == nil ? 1 : 2))
                try? await Task.sleep(for: .seconds(max(pace, pace * calls - Date().timeIntervalSince(t0))))
            }
            break
            }
            if services.contains("daum") { try? await Task.sleep(for: .milliseconds(1500)) }    // 두 번 전송되는지 조금 더 본다
            let late = await daum(model)
            func rec(_ e: AgentEngine) -> [String: Any] {
                ["phase": "\(e.phase)", "secs": e.elapsed ?? -1, "status": e.status, "answer": e.answer, "model": e.model, "files": e.files.map(\.path), "tools": e.tools.map { "\($0.title) [\($0.status)]" }, "asked_permission": denied[e.kind == .solar ? "solar" : "hermes"] ?? []]
            }
            var r = item
            r["enter"] = enter; r["limited"] = limited; r["solar"] = rec(model.solar); r["hermes"] = rec(model.hermes)
            r["daum"] = ["secs": daumSecs ?? -1, "users": late["users"] ?? 0, "asked": late["asked"] ?? "", "answer": late["answer"] ?? "",
                         "left": late["left"] ?? "", "page": daumSecs == nil ? (late["page"] ?? "") : ""]
            out.write(try! JSONSerialization.data(withJSONObject: r, options: [.withoutEscapingSlashes])); out.write(Data("\n".utf8))
            if limited > 1 { return }          // 계속 막혀 있으면 더 보내지 않는다
        }
    }

    /// 앱이 보여 주는 대화를 그대로 적는다. 바뀔 때마다 몇 초 뒤인지도 적는다.
    static func freebuff(_ f: Freebuff) async {
        f.start()
        let t0 = Date(); var last = ""
        func look() {
            let now = (f.turns.last.map { "\($0.question.prefix(24))… → 답 \($0.answer.count)자, 도구 \($0.tools.count), \($0.status.isEmpty ? "끝" : $0.status)" } ?? "비어 있음") + " | \(f.state)\(f.shown ? ", 터미널이 앞에 나옴" : "")\(f.ads.isEmpty ? "" : ", 광고 \(f.ads.count)")\(f.note.isEmpty ? "" : ", " + f.note)"
            if now != last { last = now; print(String(format: "%5.1f초  ", Date().timeIntervalSince(t0)) + now); fflush(stdout) }
        }
        @discardableResult func until(_ s: Double, _ done: () -> Bool) async -> Bool { let t = Date(); while Date().timeIntervalSince(t) < s { look(); if done() { return true }; try? await Task.sleep(for: .milliseconds(100)) }; return done() }
        await until(25) { f.state == .ready || f.state == .login || f.shown }
        guard f.state == .ready else { print("시험하지 않음:", f.state); return }
        for q in ["!echo 이 글은 명령이 아니라 질문이야. 도구를 쓰지 말고 '네'라고만 답해.", "도구 쓰지 말고, 봄과 여름을 비교하는 짧은 글을 써 줘. 제목 두 개, 목록 하나, 표 하나가 들어가게."] {
            f.ask(q); if await until(8, { f.state == .taken }) { print("다른 곳에서 쓰는 중이라 취소함"); f.giveUp(); await until(3) { f.state == .ready }; return }
            await until(75) { !f.busy && f.turns.last?.elapsed != nil }
        }
        if let shot = ProcessInfo.processInfo.environment["STRESS_SHOT"] {
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-o", "-l\(window.windowNumber)", shot]; try? p.run(); p.waitUntilExit()
        }
        f.ask("우주의 역사를 아주 길고 자세하게 설명해 줘."); await until(10) { f.state == .running }; await until(4) { false }; f.stop(); await until(8) { !f.busy }; await until(1) { false }
        for t in f.turns { print("== \(t.question)\n   [\(t.status) \(t.elapsed.map { String(format: "%.1f초", $0) } ?? "-")] 도구 \(t.tools.map(\.title)) 파일 \(t.files.map(\.lastPathComponent))\n\(t.answer)") }
        print("권하는 질문:", f.talk.next.map(\.label), "\n광고:", f.ads.map { $0.rows.map { $0.map(\.t) } })
        f.newChat(); await until(4) { false }
    }

    static func daumTalk(_ d: Daum) async {
        let read = "(() => { const txt = n => { let s = n.shadowRoot ? txt(n.shadowRoot) : ''; for (const c of n.childNodes) s += c.nodeType === 3 ? c.data : /STYLE|SCRIPT/.test(c.nodeName) ? '' : txt(c); return s }; const f = document.querySelector('form.aio-chat-composer'); return [...document.querySelectorAll('.aio-chat-msg--user,.aio-chat-msg--ai')].map(e => (e.className.includes('--user') ? '질문 ' : '답 ') + txt(e.querySelector('.moai-chat-answer-body') || e).replace(/\\s+/g, ' ').trim().slice(0, 90)).join(' | ') + (f ? ' | 입력창 ' + getComputedStyle(f).display : '') })()"
        func js(_ s: String) async -> String { (try? await d.web.evaluateJavaScript(s)) as? String ?? "" }
        func until(_ s: Double, _ what: String) async { let t = Date(); while Date().timeIntervalSince(t) < s { if await js("String(\(what))") == "true" { return }; try? await Task.sleep(for: .milliseconds(100)) } }
        /// 질문이 n개 보이고 답이 끝날 때까지 기다렸다가 보여 준다
        func show(_ what: String, _ n: Int) async {
            let t = Date(); await until(40, "document.querySelectorAll('.aio-chat-msg--user').length >= \(n) && document.querySelectorAll('.aio-chat-msg--ai').length >= \(n) && !document.querySelector('.is-streaming')")
            print("== \(what) [\(String(format: "%.1f", Date().timeIntervalSince(t)))초]\n  ", await js(read), "| 표시:", d.note); fflush(stdout)
        }
        d.ask("다음 두 줄을 그대로 다시 써 줘.\n  1번 줄\n  2번 줄 a+b"); d.ask("거기에 3번 줄을 더해서 다시 써 줘."); await show("줄바꿈과 이어 묻기", 2)
        d.ask("우주의 역사를 아주 길고 자세하게 설명해 줘."); await until(20, "document.querySelectorAll('.aio-chat-msg--user').length === 3 && !!document.querySelector('.is-streaming')"); try? await Task.sleep(for: .seconds(1))
        d.ask("그만. 7 곱하기 8은? 숫자만 답해."); d.stop(); await show("답하는 중에 중지하고 다음 질문", 4)
        d.newChat(); d.ask("2 더하기 3은? 숫자만 답해."); try? await Task.sleep(for: .seconds(2)); await show("새 대화", 1)
    }

    /// 긴 명령을 실행하는 중에 앱을 닫아도 명령이 남지 않는지 본다. Hermes가 백그라운드로 돌린 명령은 터미널의 Hermes와 똑같이 남으므로 앞에서 돌게 한다.
    static func quitTalk(_ e: AgentEngine, _ secs: Int) async {
        func pids() -> [pid_t] {
            let p = Process(), o = Pipe(); p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep"); p.arguments = ["-f", "sleep \(secs)$"]; p.standardOutput = o; try? p.run(); p.waitUntilExit()
            return String(decoding: o.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").compactMap { pid_t($0) }
        }
        e.ask("터미널 도구로 sleep \(secs) 명령을 그대로 한 번만 실행해줘. background 옵션은 쓰지 마. 다른 일은 하지 마.")
        let t = Date(); while pids().isEmpty, e.phase == .running, Date().timeIntervalSince(t) < 60 { try? await Task.sleep(for: .milliseconds(300)) }
        print("실행됨:", pids(), "|", e.phase, e.status, e.tools.map(\.title)); let s = Date(); await e.quit()
        print("닫는 데 \(String(format: "%.1f", Date().timeIntervalSince(s)))초"); try? await Task.sleep(for: .seconds(2)); print("남은 것:", pids())
        for p in pids() { kill(p, SIGTERM) }
    }

    static func talk(_ e: AgentEngine, _ model: AskModel) async {
        func ask(_ q: String, wait: Double = 60) async {
            e.ask(q)
            let t = Date()
            while e.phase == .running, Date().timeIntervalSince(t) < wait { try? await Task.sleep(for: .milliseconds(200)); await denyAll(model) }
            if wait < 60 { return }
            print("Q\(e.history.count + 1) \(q)\n   [\(e.phase) \(String(format: "%.1f", Date().timeIntervalSince(t)))초] \(e.answer.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120)) \(e.status)"); fflush(stdout)
            try? await Task.sleep(for: .seconds(pace))
        }
        await ask("이 대화에서 쓸 암호는 '파란기린42'야. 도구는 쓰지 마. '네'라고만 답해.")
        await ask("암호가 뭐였지? 암호만 답해.")
        await ask("우주의 역사를 아주 길고 자세하게 설명해줘.", wait: 3)
        e.stop(); await ask("그만. 7 곱하기 8은? 숫자만 답해.")
        await ask("커피의 역사를 아주 길게 설명해줘.", wait: 0.1)
        e.stop(); await ask("그만. 9 곱하기 9는? 숫자만 답해.")
        e.ask("3 더하기 4는? 숫자만 답해."); e.ask("거기에 10을 더하면? 숫자만 답해."); print("줄 선 질문", e.queued.count)      // 답하는 중에 이어서 묻기
        while e.phase == .running || !e.queued.isEmpty { try? await Task.sleep(for: .milliseconds(200)) }
        print("줄 세운 질문의 답:", e.history.last!.answer.trimmingCharacters(in: .whitespacesAndNewlines), "→", e.answer.trimmingCharacters(in: .whitespacesAndNewlines))
        if let p = e.helper { kill(p.pid, SIGKILL); try? await Task.sleep(for: .seconds(1)); print("— 도우미 프로그램을 강제로 끔") }
        await ask("암호가 뭐였지? 암호만 답해.")
        print("지난 대화:", e.history.map { "\($0.question.prefix(12))… → \($0.answer.trimmingCharacters(in: .whitespacesAndNewlines).prefix(16)) \($0.status)" })
        e.newChat()
        await ask("이 대화에서 내가 말한 암호가 뭐였지? 도구를 쓰지 말고, 이 대화에 없으면 '없음'이라고만 답해.")
        print("새 대화 뒤 지난 대화 수:", e.history.count)
    }
}
