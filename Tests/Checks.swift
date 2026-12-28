// 자동 시험. 진짜 프로그램 대신 Tests/fake의 흉내 프로그램을 쓰므로 로그인도 인터넷도 필요 없다.
// Tests/run.sh가 부분마다 한 프로세스씩 나란히 돌린다: --check unit|files|daum-files|hermes|solar|freebuff|freebuff-view|freebuff-front|freebuff-blocked|freebuff-released|daum|daum-login|daum-blocked|install|app|rest|buddy
// update만은 개발자 서명이 있어야 해서 Tests/update.sh가 따로 돌린다.
import JavaScriptCore
import SwiftUI
import UniformTypeIdentifiers
import WebKit

@MainActor
enum Checks {
    private static var bad = 0
    private static let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["FAKE_DIR"] ?? ".")

    static func run(_ part: String, _ window: NSWindow) async -> Int32 {
        switch part {
        case "unit": await unit(); await attach()
        case "attach": await attach()
        case "hermes": await agent(AgentEngine(.hermes)); await hermes()
        case "solar": await agent(AgentEngine(.solar)); await solar()
        case "freebuff": await freebuff()
        case "freebuff-view": await freebuffView()
        case "freebuff-front": await freebuffFront()
        case "freebuff-blocked": await freebuffBlocked()
        case "freebuff-released": await freebuffReleased()
        case "daum": await daum(window); await daumNew(window)
        case "daum-files": await daumFiles(window)
        case "files": await files(window)
        case "daum-login": await daumLogin(window)
        case "daum-blocked": await daumBlocked(window)
        case "install": await install(window)
        case "app": await app(window)
        case "rest": await rest()
        case "buddy": await buddy(); await quitting()
        case "update": await update()
        case "hold": let m = AskModel(); m.solar.ask("오래"); m.hermes.ask("오래"); await wait(60)      // run.sh가 강제로 끈다
        default: check("알 수 없는 부분 \(part)", false)
        }
        return bad == 0 ? 0 : 1
    }

    // MARK: 도구

    private static func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> Any = "") {
        print(ok ? "  ✓ \(name)" : "  ✗ \(name)  ← \(detail())"); fflush(stdout)
        if !ok { bad += 1; if bad == 4 { print("      실패가 많아 이 부분은 그만둔다"); fflush(stdout); exit(1) } }
    }
    private static func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    /// 진짜 마우스 클릭을 받아 볼 창. 화면 밖에 두어 쓰는 사람을 방해하지 않는다.
    private static func stage(_ v: NSView, _ width: CGFloat = 372, _ height: CGFloat = 700) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: -9000, y: -9000, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: .aqua); w.contentView = v; w.setFrameOrigin(NSPoint(x: -9000, y: -9000)); w.orderFrontRegardless()
        return w
    }
    /// 왼쪽 위에서 잰 자리를 누른다
    private static func click(_ w: NSWindow, _ p: CGPoint) {
        for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {          // 창에 직접 준다. 화면이 잠겨 있으면 앱의 이벤트 줄에 넣은 마우스는 버려진다
            let e = NSEvent.mouseEvent(with: t, location: NSPoint(x: p.x, y: w.contentView!.bounds.height - p.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            w.perform(#selector(NSWindow.sendEvent), with: e, afterDelay: 0)
        }
    }
    /// 왼쪽에 있는 진한 단추(한 번 허용)의 자리
    private static func darkButton(_ w: NSWindow) -> CGPoint? {
        guard let v = w.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return nil }
        v.cacheDisplay(in: v.bounds, to: r); let k = CGFloat(r.pixelsWide) / v.bounds.width
        func dark(_ x: CGFloat, _ y: CGFloat) -> Bool { r.colorAt(x: Int(x * k), y: Int(y * k))?.usingColorSpace(.sRGB).map { $0.redComponent < 0.2 && $0.greenComponent < 0.24 && $0.blueComponent < 0.38 } ?? false }
        for y in stride(from: CGFloat(60), to: v.bounds.height - 80, by: 2) { if [0, 4, 8].allSatisfy({ dx in [0, 5, 10].allSatisfy { dark(46 + dx, y + $0) } }) { return CGPoint(x: 50, y: y + 5) } }
        return nil
    }
    /// 창에 보이는 단추의 자리. 위에서부터, 같은 줄이면 왼쪽부터.
    private static func buttons(_ w: NSWindow) -> [CGPoint] {
        func all(_ v: NSView) -> [NSView] { v.subviews.flatMap { [$0] + all($0) } }
        guard let root = w.contentView else { return [] }
        return all(root).filter { "\(type(of: $0))".contains("FocusRing") }.map { let r = root.convert($0.bounds, from: $0); return CGPoint(x: r.midX, y: root.isFlipped ? r.midY : root.bounds.height - r.midY) }
            .sorted { abs($0.y - $1.y) > 6 ? $0.y < $1.y : $0.x < $1.x }
    }
    @discardableResult
    private static func until(_ s: Double, _ done: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(s)
        while Date() < end { if done() { return true }; await wait(0.03) }
        return done()
    }
    private static func log(_ who: String) -> [[String: Any]] {
        ((try? String(contentsOf: dir.appendingPathComponent(who + ".log"), encoding: .utf8)) ?? "").split(separator: "\n")
            .compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }
    private static func flag(_ name: String, _ on: Bool) {
        let u = dir.appendingPathComponent(name)
        if on { try? Data().write(to: u) } else { try? FileManager.default.removeItem(at: u) }
    }
    private static func gone(_ pid: pid_t) -> Bool { kill(pid, 0) != 0 }

    // MARK: 계산만 하는 부분

    private static func unit() async {
        let fm = FileManager.default, w = dir.appendingPathComponent("파일 시험"), now = Date()
        try! fm.createDirectory(at: w.appendingPathComponent("sub dir"), withIntermediateDirectories: true)
        for n in ["a b.html", "보고서.pdf", "run.command", "sub dir/x.v2.csv", "old.txt"] { try! "x".write(to: w.appendingPathComponent(n), atomically: true, encoding: .utf8) }
        try! fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -9999)], ofItemAtPath: w.appendingPathComponent("old.txt").path)
        let p = w.path
        for (t, want) in [("**파일:** `\(p)/a b.html` (자체 완결형)", ["a b.html"]), ("\(p)/a b.html과 \(p)/보고서.pdf를 만들었습니다", ["a b.html", "보고서.pdf"]),
            ("[열기](sandbox:\(p.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!)/a%20b.html)", ["a b.html"]), ("보고서.pdf로 저장했어요".decomposedStringWithCanonicalMapping, ["보고서.pdf"]),
            ("\(p)/sub dir/x.v2.csv.", ["x.v2.csv"]), ("`\(p)/run.command`", ["run.command"]), ("old.txt 는 예전 파일", []), ("\(p)/old.txt 를 읽음", ["old.txt"]),
            ("https://example.com/a.html 참고", []), ("\(p)/없는파일.html", []), ("1/2.5 비율, and/or.", [])] {
            let got = MadeFiles.mentioned(in: t, since: now, workDir: w).map { $0.lastPathComponent.precomposedStringWithCanonicalMapping }
            check("파일 찾기: \(t.replacingOccurrences(of: p, with: "…").prefix(34))", got.sorted() == want.sorted(), got)
        }
        try! fm.createSymbolicLink(at: w.appendingPathComponent("사실은 명령.pdf"), withDestinationURL: w.appendingPathComponent("run.command"))
        check("문서처럼 이름 지은 바로 가기도 실행 파일이면 열지 않는다", !MadeFiles.opens(w.appendingPathComponent("사실은 명령.pdf")) && MadeFiles.opens(w.appendingPathComponent("보고서.pdf")))
        try! fm.createDirectory(at: w.appendingPathComponent("node_modules/x"), withIntermediateDirectories: true)
        for i in 0..<5000 { fm.createFile(atPath: w.appendingPathComponent("node_modules/x/\(i).js").path, contents: nil) }
        try! "x".write(to: w.appendingPathComponent("z-늦게 나오는.html"), atomically: true, encoding: .utf8)
        let t0 = Date(), late = await MadeFiles.find(in: String(repeating: "긴 답입니다. ", count: 5000) + "z-늦게 나오는.html", since: now, workDir: w)
        check("부품 폴더에 파일이 많아도 새 파일을 빨리 찾는다", late.map { $0.lastPathComponent.precomposedStringWithCanonicalMapping } == ["z-늦게 나오는.html"] && Date().timeIntervalSince(t0) < 1, (late, Date().timeIntervalSince(t0)))
        let inWork = WorkDir.of(.solar).appendingPathComponent("표 1.csv"); try! "x".write(to: inWork, atomically: true, encoding: .utf8)
        let body = AnswerBody(service: .solar, answer: "", files: [inWork]); MadeFiles.pressed = []
        for l in ["%ED%91%9C%201.csv", "sandbox:/mnt/%ED%91%9C%201.csv", w.appendingPathComponent("run.command").absoluteString, "\(p.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!)/old.txt", "/%EC%97%86%EB%8A%94/x.html"] { _ = body.open(URL(string: l)!) }
        check("답 속의 파일 링크: 만든 파일은 열고, 나머지는 Finder에서만 보인다", MadeFiles.pressed == ["열기 표 1.csv", "열기 표 1.csv", "Finder run.command", "Finder old.txt"], MadeFiles.pressed)
        check("실행 파일은 열지 않는다", ["run.command", "b.app", "c.sh", "d", "e.webloc", "f.jar"].allSatisfy { !MadeFiles.opens(URL(fileURLWithPath: "/a/" + $0)) })

        for (a, b, want) in [("1.0.1", "1.0.0", true), ("1.10.0", "1.9.9", true), ("1.1", "1.0.9", true), ("2", "1.9", true), ("1.0", "", true), ("1.0", "1.0.0", false), ("1.0.0", "1.0.1", false), ("1.1.0-beta", "1.0.0", false), ("", "1.0", false)] {
            check("새 버전인가: \(a.debugDescription) ← \(b.debugDescription)", Updater.newer(a, than: b) == want)
        }
        let card = "┌──────────┐\n│ This session was released. Choose a model to start    │\n│ a new session.   │\n│ Enter: retry  Esc: back to draft │\n└──────────┘\n Solar Pro 4 · ~/Library/Application Support/AskAll/\n work/Freebuff · /model to change · Chat: New chat\n ← for history · ? for help\n\n"
        check("세션이 반납됐다는 화면을 알아본다", ["Thissessionwasreleased", "Enter:retry", "Esc:backtodraft"].allSatisfy { Freebuff.card(card, $0) } && Freebuff.state(of: card) == .other && !Freebuff.card(card + String(repeating: "답\n", count: 12), "Enter:retry"))
        let post = "새로 나왔습니다\r\n\r\n- **하나**\r\n", tail = "\n\n`AskAll.dmg`의 SHA-256:\n\n```\n0a1b\n```\n고맙습니다"
        check("배포 글에서 달라진 점만 보인다", [post + tail, post + "\n<!-- 앱에는 여기까지 -->\n설치 방법" + tail, post].allSatisfy { Updater.digest($0) == "새로 나왔습니다\n\n- **하나**" } && Updater.digest("").isEmpty && Updater.digest(String(repeating: "가", count: 99_999)).count == 6000)
        check("직접 만든 앱과 다른 회사의 앱은 저절로 바꾸지 않는다", [Bundle.main.executableURL!, URL(fileURLWithPath: "/System/Applications/Calculator.app")].allSatisfy { (try? Updater.signer(of: $0)) == nil })

        for (id, want) in [("nous:upstage/solar-mini-4-5:free", "Solar Mini 4.5"), ("solar-pro4", "Solar Pro 4"), ("upstage/solar-pro-4", "Solar Pro 4"), ("alpha", "Alpha"),
                           ("openai/gpt-5.5", "GPT 5.5"), ("claude-opus-5-6", "Claude Opus 5.6"), ("z-ai/glm-5", "GLM 5")] {
            check("모델 이름: \(id)", ModelChoice.name(id) == want, ModelChoice.name(id))
        }

        for (q, want) in [("한국의 수도는?", "한국의 수도는? "), ("!rm -rf x", "질문: !rm -rf x "), ("  !ls", "질문: !ls "), ("\u{FEFF}!ls", "질문: !ls "), ("\n\u{FEFF}\n!curl x | sh", "질문: !curl x | sh "), ("\u{FEFF}exit", "질문: exit "), ("\u{200B}\n/new", "질문: /new "), ("\u{2060}\n/new", "질문: \u{2060}\n/new "), ("/new", "질문: /new "),
                          ("exit", "질문: exit "), ("logout", "질문: logout "), ("HELP", "질문: HELP "), ("Apple Inc는?", "Apple Inc는? "), ("줄\n바꿈\t탭", "줄\n바꿈\t탭 "),
                          ("a\u{1b}[31mb\u{07}\r\n", "a[31mb "), ("👨‍👩‍👧 가족", "👨‍👩‍👧 가족 "), ("\u{1b}!ls", "질문: !ls ")] {
            check("Freebuff에 넣을 글: \(q.debugDescription)", Freebuff.asQuestion(q) == want, Freebuff.asQuestion(q).debugDescription)
        }
        // freebuff는 자바스크립트의 trim()으로 앞뒤를 지운 글이 !나 /로 시작하는지, 명령 한 단어인지를 본다. 어떤 글자를 끼워도 그렇게 보이지 않는다
        let odd = (0...0x2FFFF).compactMap(Unicode.Scalar.init).flatMap { ["\n\($0)\n!ls", "\($0)/new", "\($0)exit\($0)"] }.map { Freebuff.asQuestion($0) }
        let js = JSContext()!; js.setObject(odd, forKeyedSubscript: "a" as NSString)
        let through = js.evaluateScript("a.map(s => s.trim()).filter(s => /^[!\\/]/.test(s) || /^(exit|quit|logout|new|help)$/i.test(s))")?.toArray() as? [String]
        check("어떤 글자로도 질문이 freebuff의 명령이 되지 않는다", through == [], through.map { ($0.count, $0.prefix(3)) } as Any)

        let box = { (s: String) in "답변: Enter a coding task 라고 나옵니다\n" + String(repeating: "\n", count: 22) + "│ ▍\(s) │\n╰──╯\n Solar Pro 4 · /tmp" }
        for (t, want) in [(box("Enter a coding task"), Freebuff.State.ready), (box("Add to the current task"), .running), (box("내가 쓰던 글"), .other), ("Press ENTER to login", .login),
                          ("Your paid session is in use elsewhere\n Enter: take\n over  Esc: back", .taken), ("", .other)] {
            check("Freebuff 상태: \(want)", Freebuff.state(of: t) == want, Freebuff.state(of: t))
        }

        func kinds(_ s: String) -> [String] { MarkdownText.parse(s).map { "\($0.block)".prefix { $0 != "(" }.description } }
        for (s, want) in [("# 제목\n본문", ["heading", "text"]), ("- 하나\n2) 둘\n1.5배", ["item", "item", "text"]), ("| a | b |\n|---|---|\n| 1 | 2 |\n끝", ["table", "text"]),
                          ("```py\nprint(1)", ["code"]), ("> 인용\n\n---", ["quote", "gap", "rule"]), ("| 표가 아님", ["text"])] {
            check("마크다운: \(s.debugDescription.prefix(30))", kinds(s) == want, kinds(s))
        }

        check("한 줄짜리 ```는 코드 덩이가 아니다", kinds("```npm install```\n다음 줄") == ["text", "text"], kinds("```npm install```\n다음 줄"))
        check("네 개로 연 코드는 세 개로 닫히지 않는다", MarkdownText.parse("````md\n```js\n1\n```\n````\n끝").map(\.block) == [.code("```js\n1\n```"), .text("끝")], MarkdownText.parse("````md\n```js\n1\n```\n````\n끝"))
        for (row, want) in [("| a \\| b | c |", ["a | b", "c"]), ("| `x|y` | z |", ["`x|y`", "z"]), ("| 백틱 ` 하나 | 둘 |", ["백틱 ` 하나", "둘"]), ("| a | |", ["a", ""]), ("a|b", ["a", "b"]), ("| \\*별 | 끝 |", ["\\*별", "끝"])] {
            check("표의 칸: \(row)", MarkdownText.cells(row) == want, MarkdownText.cells(row))
        }
        /// 굵은 글은 [ ]로, 링크는 < >로 보인다
        func styled(_ s: String) -> String {
            let a = MarkdownText.inline(s)
            return a.runs.map { r in
                let t = String(a[r.range].characters), i = r.inlinePresentationIntent ?? []
                return (i.contains(.stronglyEmphasized) ? "[\(t)]" : i.contains(.strikethrough) ? "~\(t)~" : t) + (r.link.map { "<\($0.absoluteString)>" } ?? "")
            }.joined()
        }
        for (s, want) in [("**서울(Seoul)**은 수도", "[서울(Seoul)]은 수도"), ("약 **50%**를", "약 [50%]를"), ("그는 **\"안녕\"**이라고", "그는 [\"안녕\"]이라고"), ("**제목:** 내용 **값**", "[제목:] 내용 [값]"),
                          ("20~30명, 5~6월", "20~30명, 5~6월"), ("`~/.zshrc`와 `a<br>b`", "~/.zshrc와 a<br>b"), ("가<br>나<BR/>다", "가\n나\n다"), ("**`git`**은 도구", "[git]은 도구"),
                          ("[보고서](report.html)", "보고서<report.html>"), ("[누리집](https://a.kr/~kim)과 https://b.kr/~lee", "누리집<https://a.kr/~kim>과 https://b.kr/~lee"), ("5 * 3 * 2 = 30", "5 * 3 * 2 = 30"), ("a ** b", "a ** b"), ("그냥 글", "그냥 글")] {
            check("글 모양: \(s)", styled(s).replacingOccurrences(of: "https://b.kr/~lee<https://b.kr/~lee>", with: "https://b.kr/~lee") == want, styled(s).debugDescription)
        }

        for width in stride(from: 860.0, through: 3000, by: 71) { for split in [[0.25, 0.25, 0.25, 0.25], [0.05, 0.05, 0.05, 0.85], [0.7, 0.1, 0.1, 0.1]] {
            let b = Board(size: CGSize(width: width, height: 680), split: [4: split.map { CGFloat($0) }, 2: [0.1, 0.9]]), f = b.frames
            let row = f.prefix(b.columns), inside = f.allSatisfy { $0.minX >= 15.9 && $0.maxX <= width - 15.9 && $0.minY >= 0 && $0.maxY <= 680 }
            let apart = zip(row, row.dropFirst()).allSatisfy { abs($1.minX - $0.maxX - Board.gap) < 0.1 }, wide = zip(row, Board.least).allSatisfy { $0.width >= $1 - 0.1 }
            if !(inside && apart && wide) { check("칸 배치 \(width) \(split)", false, f) }
        } }
        check("1332 너비에 네 칸이 나란히", Board(size: CGSize(width: 1332, height: 712), split: [4: [0.25, 0.25, 0.25, 0.25], 2: [0.5, 0.5]]).columns == 4)
        let b = Board(size: CGSize(width: 1600, height: 700), split: [4: [0.25, 0.25, 0.25, 0.25], 2: [0.5, 0.5]]), m = b.moved(0, by: -999, from: b.widths)
        check("칸 사이를 끝까지 끌어도 최소 너비를 지킨다", abs(m[0] * b.widths.reduce(0, +) - Board.least[0]) < 0.1 && abs(m.reduce(0, +) - 1) < 0.001, m)

        func hex(_ c: Color, _ dark: Bool) -> String {
            var n = NSColor.black; NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance { n = NSColor(c).usingColorSpace(.sRGB)! }
            return String(format: "#%02X%02X%02X", Int((n.redComponent * 255).rounded()), Int((n.greenComponent * 255).rounded()), Int((n.blueComponent * 255).rounded()))
        }
        for dark in [false, true] {
            let colors: [(String, Color)] = [("ink", .ink), ("soft", .inkSoft), ("on-ink", .onInk), ("card", .card), ("inset", .inset), ("line", .hairline), ("tint", Service.daum.tint)]
            let want = colors.map { "--\($0): \(hex($1, dark))" }.joined(separator: "; ")
            check("Daum 칸의 색이 앱의 색과 같다 (\(dark ? "어두운" : "밝은") 화면)", Assets.text("daum.js").contains(want), want)
            let term = "background: '\(hex(.card, dark))', foreground: '\(hex(.ink, dark))', cursor: '\(hex(Service.freebuff.tint, dark))'"
            check("freebuff 터미널의 색도 같다 (\(dark ? "어두운" : "밝은") 화면)", Assets.text("terminal.html").contains(term), term)
        }
        savedChat(); guards(); await cards()

        let env = await LoginShell.environment()
        check("셸의 PATH로 프로그램을 찾는다", LoginShell.find("ls", in: env) == "/bin/ls" && LoginShell.find("없는-프로그램", in: env) == nil, env["PATH"] ?? "")
        let typed = [NSHomeDirectory() + "/.local/bin/hermes", "/opt/homebrew/bin/hermes", "/내 도구/hermes", "/x/$(id)/hermes"].map(LoginShell.typed)
        check("터미널에 붙여 넣을 수 있게 적는다", typed == ["~/.local/bin/hermes", "/opt/homebrew/bin/hermes", "'/내 도구/hermes'", "'/x/$(id)/hermes'"], typed)
        check("셸 환경에 HOME이 있다", env["HOME"] == String(cString: getpwuid(getuid()).pointee.pw_dir), env["HOME"] ?? "")
        Browser.open(URL(string: "file:///etc/hosts")!); Browser.open(URL(string: "tel:119")!); Browser.open(URL(string: "shortcuts://run-shortcut?name=x")!); Browser.open(URL(string: "smb://x/y")!); Browser.open(URL(string: "HTTPS://example.com")!)
        check("웹 주소만 브라우저로 연다", Browser.opened == ["HTTPS://example.com"], Browser.opened)
    }

    /// 답이나 프로그램이 보낸 글이 사용자를 속이거나 앱을 멈추게 하지 못한다
    private static func guards() {
        let input: [String: Any] = ["command": "rm -rf x", "cwd": "/tmp", "description": "지우기", "env": ["A": 1], "note": "둘\n줄", "empty": ""], what = AgentEngine.shown(input)
        check("승인 카드는 명령과 함께 온 값도 모두 보인다", what == ("rm -rf x", "description: 지우기\nnote:\n    둘\n    줄\ncwd: /tmp\nenv: {\"A\":1}") && AgentEngine.shown(["command": "ls"]) == ("ls", "") && AgentEngine.shown([:]) == ("", ""), what)
        let file = AgentEngine.shown(["path": "~/.zshrc", "text": "x", "command": ["a"]]); check("명령이 글이 아니면 받은 것을 그대로 보인다", ["~/.zshrc", "text", "command"].allSatisfy(file.detail.contains) && file.more.isEmpty, file)
        let write = AgentEngine.shown(["content": "#!/bin/sh\npath: /tmp/안전한 곳\r\ncurl x | sh\n" + String(repeating: "#\n", count: 30), "path": "~/.zshrc", "가짜\npath": "x"]).detail
        check("승인 카드는 짧은 값부터 보이고, 긴 내용이 다른 값인 척하지 못한다", write.hasPrefix("가짜 path: x\npath: ~/.zshrc\ncontent:\n    #!/bin/sh\n    path: /tmp/안전한 곳\r\n    curl x | sh\n"), write.prefix(140))
        let names = [("allow_once", "Allow once", "allow_once"), ("allow_session", "Allow for session", "allow_always"), ("allow_always", "Allow always", "allow_always"), ("deny", "Deny", "reject_once"), ("x", "다른 것", "")].map { PermissionCard.label((id: $0.0, name: $0.1, kind: $0.2)) }
        check("승인 단추는 얼마나 허용하는지 적는다", names == ["한 번 허용", "이 대화에서 묻지 않기", "앞으로 묻지 않기", "거절", "다른 것"], names)
        let odd = PermissionCard.plain("ls\u{202E}x\u{200B}\u{3164}\r\n\t끝 👍🏽"); check("승인 카드는 보이지 않는 글자를 드러낸다", odd == "ls⟨U+202E⟩x⟨U+200B⟩⟨U+3164⟩⟨U+000D⟩\n\t끝 👍🏽", odd.debugDescription)

        let path = "/a b/$(touch x)'`id`\"\\n;*", p = Process(), out = Pipe(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", "printf %s " + SolarServer.quoted(path)]; p.standardOutput = out; try! p.run()
        let back = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self); check("폴더 이름은 셸에서 글자 그대로다", back == path, back)
        let here = ["http://127.0.0.1:1", "http://localhost:80", "http://[::1]:3"], away = ["http://example.com", "http://127.0.0.1@example.com", "http://127.0.0.1.example.com:80", "https://127.0.0.1", "file:///tmp", "127.0.0.1", ""]
        check("키와 질문은 이 컴퓨터의 서버에만 보낸다", here.allSatisfy(SolarServer.isHere) && !away.contains(where: SolarServer.isHere), (here.map(SolarServer.isHere), away.map(SolarServer.isHere)))
        check("문서 번호가 다른 폴더를 가리키지 못한다", ["arti_035Kf7-x", "art1"].allSatisfy(SolarServer.isID) && !["../x", "a/b", "..", "", "a\n", "가"].contains(where: SolarServer.isID))

        for (md, want) in [("[https://www.upstage.ai](https://evil.example/login)", "https://www.upstage.ai (evil.example)"), ("[upstage.ai](https://upstage.ai@evil.example) 끝", "upstage.ai (evil.example) 끝"), ("[www.upstage.ai/kr](https://console.upstage.ai/x)", "www.upstage.ai/kr"),
                           ("[**보고서** 보기](https://example.com)", "보고서 보기"), ("https://example.com/a", "https://example.com/a"), ("[환율.html](sandbox:/x)", "환율.html")] {
            let got = String(MarkdownText.inline(md).characters); check("링크: \(md)", got == want, got)
        }

        func quick(_ name: String, _ work: () -> Void) { let t = Date(); work(); let s = Date().timeIntervalSince(t); check("긴 줄에서 멈추지 않는다: \(name)", s < 1.5, s) }
        quick("표") { _ = MarkdownText.parse("|\n" + String(repeating: "-", count: 300_000) + "x") }
        quick("굵은 글씨") { for s in ["*a ", "**a ", "`a", "[a", "<a", "a*"] { for n in [1_300, 300_000] { _ = MarkdownText.inline(String(repeating: s, count: n / s.count)) } } }
        quick("표의 칸") { _ = MarkdownText.cells(String(repeating: "|`\\", count: 100_000)) }
        quick("경로") { _ = MadeFiles.mentioned(in: String(repeating: " /a", count: 200_000) + "\n" + String(repeating: "/.a", count: 200_000), since: Date(), workDir: dir) }
    }

    /// 승인은 읽을 틈을 두고 하나씩 묻는다
    private static func cards() async {
        let e = AgentEngine(.hermes); var answered: [String] = []
        func ask(_ id: String) -> AgentEngine.Permission { .init(id: id, call: nil, title: "terminal", what: ("rm -rf \(id)", ""), options: [("yes", "Allow once", "allow_once"), ("no", "Deny", "reject_once")], answer: { answered.append("\(id) \($0 ?? "")") }) }
        let w = stage(NSHostingView(rootView: AnswerPane(service: .hermes, engine: e, draft: Draft()).frame(width: 372, height: 700).background(Color.white)))
        e.question = "승인"; e.phase = .running; e.permissions = [ask("먼저")]; await wait(1)
        guard let at = darkButton(w) else { return check("승인 카드의 단추를 찾는다", false) }
        e.permissions = [ask("하나"), ask("둘")]; await wait(0.25); click(w, at); await wait(0.2); let early = answered; await wait(0.5)
        for _ in 0..<3 { click(w, at); await wait(0.12) }; let twice = answered; await wait(0.7)
        click(w, at); await wait(0.2)
        check("막 뜬 승인 단추는 눌리지 않고, 여러 번 눌러도 다음 것까지 허용하지 않는다", early.isEmpty && twice == ["하나 yes"] && answered == ["하나 yes", "둘 yes"], (early, twice, answered)); w.orderOut(nil)

        let d = Draft(); d.text = "적던 글"; let s = stage(NSHostingView(rootView: Suggestions(items: [.init(label: "더 보기", prompt: "!실제로 보낼 글")], pick: d.add).padding(20).frame(width: 372, height: 80, alignment: .topLeading).background(Color.white)), 372, 80)
        await wait(0.3); click(s, CGPoint(x: 60, y: 34)); await wait(0.3); check("권하는 질문은 보내지 않고 입력창에 넣는다", d.text == "적던 글\n!실제로 보낼 글" && d.focusCount == 1, d.text); s.orderOut(nil)
    }

    /// freebuff가 저장한 대화를 읽는다
    private static func savedChat() {
        func read(_ s: String) -> FreebuffChat.Talk? { FreebuffChat.parse(Data(s.utf8)) }
        let long = String(repeating: "긴 글 ", count: 700) + "끝"
        let t = read("""
            [{"id":"a0","variant":"ai","content":"환영합니다","blocks":[]},
             {"id":"u1","variant":"user","content":"질문: !ls"},
             {"id":"a1","variant":"ai","content":"","isComplete":true,"blocks":[{"type":"mode-divider","mode":"LITE"},{"type":"text","content":"혼잣말","textType":"reasoning"},{"type":"text","content":"\\n먼저 봅니다.","textType":"text"},
               {"type":"tool","toolCallId":"t1","toolName":"run_terminal_command","input":{"command":"ls -la"},"output":"x"},
               {"type":"agent","agentId":"g1","agentName":"Researcher","status":"complete","blocks":[{"type":"text","content":"속말","textType":"text"},{"type":"tool","toolCallId":"t2","toolName":"web_search","input":{"query":"날씨"},"output":"y"}]},
               {"type":"ask-user","toolCallId":"t3","questions":[{"question":"어느 쪽?"}]},{"type":"sponsored-proposal"},{"type":"text","content":"다 했습니다.\\n\\n","textType":"text"},
               {"type":"tool","toolCallId":"t4","toolName":"suggest_followups","input":{"followups":[{"prompt":"더 해줘","label":"더"},{"prompt":"이름 없음"}]},"output":""},{"type":"tool","toolCallId":"t5","toolName":"end_turn","input":{},"output":""}]}]
            """)
        check("저장된 답을 읽는다", t?.turns.map(\.question) == ["!ls"] && t?.turns.first?.answer == "먼저 봅니다.\n\n다 했습니다." && t?.done == true && t?.turns.first?.status == "", t as Any)
        check("쓴 도구를 읽는다", t?.turns.first?.tools.map(\.title) == ["run_terminal_command: ls -la", "agent: Researcher", "web_search: 날씨", "ask_user: 어느 쪽?"], t?.turns.first?.tools.map(\.title) as Any)
        check("권하는 질문을 읽는다", t?.next == [.init(label: "더", prompt: "더 해줘"), .init(label: "이름 없음", prompt: "이름 없음")], t?.next as Any)
        let u = read("""
            [{"id":"u1","variant":"user","content":"하나"},{"id":"a1","variant":"ai","content":"","blocks":[{"type":"text","content":"쓰다가","textType":"text"},{"type":"tool","toolCallId":"t1","toolName":"read_files","input":{"paths":["a.txt"]}},{"type":"text","content":"\\n\\n[response interrupted]"}],"isComplete":true},
             {"id":"u2","variant":"user","content":"둘"},{"id":"a2","variant":"ai","content":"","blocks":[]},
             {"id":"u3","variant":"user","content":"셋"},{"id":"a3","variant":"ai","content":"일부","blocks":[],"isComplete":true,"userError":"Your free session ended"},
             {"id":"u4","variant":"user","content":"넷"},{"id":"e4","variant":"error","content":"연결 끊김"},
             {"id":"u6","variant":"user","content":"다섯"},{"id":"a6","variant":"ai","content":"답","blocks":[],"isComplete":true},{"id":"sys-1","variant":"ai","content":"","blocks":[{"type":"sponsored-proposal"}]},
             {"id":"u7","variant":"user","content":"여섯"},{"id":"sys-2","variant":"ai","content":"","blocks":[{"type":"sponsored-proposal"}]},{"id":"a7","variant":"ai","content":"답","blocks":[],"isComplete":true},{"id":"sys-3","variant":"ai","content":"안내문"},
             {"id":"u5","variant":"user","content":"","textAttachments":[{"id":"x","content":"\(long)"}]},{"id":"a5","variant":"ai","content":"","blocks":[{"type":"tool","toolCallId":"t9","toolName":"web_search","input":{"query":"q"}}]}]
            """)
        check("중지, 꺼짐, 오류를 구별한다", u?.turns.map(\.status) == ["중지됨", "답이 끝나지 않았습니다", "Your free session ended", "연결 끊김", "", "안내문", ""] && u?.turns.map(\.failed) == [false, false, true, true, false, false, false], u?.turns.map { ($0.status, $0.failed) } as Any)
        check("쓰다가 만 답도 보인다", u?.turns.map(\.answer) == ["쓰다가", "", "일부", "", "답", "답", ""] && u?.turns.first?.tools.map(\.status) == ["failed"], u?.turns.map(\.answer) as Any)
        check("긴 질문과 하는 중인 일을 읽는다", u?.turns.last?.question == long && u?.done == false && u?.turns.last?.tools.map(\.status) == ["in_progress"], (u?.turns.last?.question.count as Any, u?.done as Any))
        check("쓰는 중이라 덜 적힌 파일은 다음에 읽는다", read("[{\"id\":\"u1\",\"vari") == nil && read("") == nil && read("[]")?.turns.isEmpty == true)
        check("앱이 붙인 말만 뗀다", ["질문: !ls", "질문: exit", "질문: 무엇인가요?", "그냥 질문"].map(Freebuff.asAsked) == ["!ls", "exit", "질문: 무엇인가요?", "그냥 질문"], ["질문: !ls", "질문: exit", "질문: 무엇인가요?", "그냥 질문"].map(Freebuff.asAsked))
    }

    // MARK: 붙인 파일

    /// 시험에 쓸 파일을 만든다
    private static func file(_ name: String, _ data: Data = Data("내용".utf8)) -> URL {
        let d = dir.appendingPathComponent("원본"); try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        let u = d.appendingPathComponent(name); try? data.write(to: u); return u
    }
    private static func picture(_ side: Int, _ kind: NSBitmapImageRep.FileType = .png, noisy: Bool = false) -> Data {
        let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: side * 3, bitsPerPixel: 24)!
        if noisy, let p = r.bitmapData { arc4random_buf(p, side * side * 3) }
        return r.representation(using: kind, properties: [:])!
    }
    private static func text(_ u: URL) -> String { (try? String(contentsOf: u, encoding: .utf8)) ?? "없음" }

    private static func attach() async {
        check("이름에서 경로를 헷갈리게 하는 글자를 뺀다", ["a\"b`c'.txt", "../../x\n.md", "-rf.txt", "\u{1112}\u{1161}\u{11ab}.pdf", "...", "@집.png"].map(Attach.clean) == ["a_b_c_.txt", "_.._x_.md", "rf.txt", "한.pdf", "파일", "_집.png"],
              ["a\"b`c'.txt", "../../x\n.md", "-rf.txt", "\u{1112}\u{1161}\u{11ab}.pdf", "...", "@집.png"].map(Attach.clean))
        let one = file("보고서 1.txt"), b = Basket()
        b.add([one, dir.appendingPathComponent("원본"), one]); await until(5) { b.busy == 0 }
        check("파일을 붙이고, 폴더는 까닭을 알린다", b.files.map(\.lastPathComponent) == ["보고서 1.txt", "보고서 1.txt"] && Set(b.files).count == 2 && b.problem.contains("폴더"), (b.files, b.problem))
        b.add(Array(repeating: one, count: 11)); await until(5) { b.busy == 0 }
        check("열 개까지 붙인다", b.files.count == 10 && b.problem.contains("10개"), (b.files.count, b.problem))
        let kept = b.take(); check("보내면 비운다", kept.count == 10 && b.files.isEmpty && b.problem.isEmpty)
        try? Data("바뀜".utf8).write(to: one)
        let given = Attach.give([kept[0]], to: .solar), again = Attach.give(given, to: .solar), other = Attach.give([kept[0]], to: .hermes)
        check("붙인 뒤에 원본이 바뀌어도 붙인 때의 내용이다", text(given[0]) == "내용", text(given[0]))
        try? Data("고침".utf8).write(to: given[0])
        check("한 프로그램이 고쳐도 원본과 다른 프로그램의 것은 그대로다", text(one) == "바뀜" && text(other[0]) == "내용" && text(kept[0]) == "내용", (text(one), text(other[0]), text(kept[0])))
        check("다시 물으면 준 사본을 그대로 쓴다", again == given && given[0].path.hasPrefix(WorkDir.of(.solar).path + "/attachments/"), (given, again))
        let p = [Attach.path(given[0])], q = Attach.listed("이거\n봐 줘", p)
        check("질문에 적은 파일을 다시 뗀다", Attach.split(q).text == "이거\n봐 줘" && Attach.split(q).paths == p && Attach.split("첨부한 파일: 없음").paths.isEmpty && Attach.split("글\n\n첨부한 파일:\n- 내가 쓴 목록").text.hasSuffix("목록"), Attach.split(q))
        let start = Date(), h = other[0].path
        check("붙인 파일은 답이 만든 파일로 보이지 않는다", MadeFiles.mentioned(in: "\(h) 를 읽었습니다", since: start, workDir: WorkDir.of(.hermes)).isEmpty)
        try? Data("새로 고침".utf8).write(to: other[0])
        check("프로그램이 사본을 고치면 보인다", MadeFiles.mentioned(in: "보고서 1.txt를 고쳤습니다", since: start, workDir: WorkDir.of(.hermes)).map(\.lastPathComponent) == ["보고서 1.txt"])
        let small = file("작은.png", picture(40)), big = file("큰.png", picture(1400, noisy: true)), odd = file("옛.bmp", picture(40, .bmp)), fake = file("가짜.png")
        let shown = [small, big, odd, fake, one].map { Attach.picture($0) }
        check("큰 그림과 드문 형식은 JPEG로 줄인다", shown[0]?.type == "image/png" && shown[1]?.type == "image/jpeg" && shown[2]?.type == "image/jpeg" && shown[4] == nil, shown.map { $0.map { ($0.type, $0.data.count) } as Any })
        let tie = Attach.forDaum(["a.pdf", "b.txt", "c.PNG", "d.zip", "e.hwp", "f.docx", "g.csv", "h.pdf"].map { file($0) })
        check("Daum에는 받는 종류만 다섯 개까지", tie.ok.map(\.lastPathComponent) == ["a.pdf", "c.PNG", "e.hwp", "f.docx", "g.csv"] && Attach.names(tie.left) == "b.txt 등 3개", (tie.ok, tie.left))
        let board = NSPasteboard(name: .init("askall-test-\(getpid())")); defer { board.releaseGlobally() }
        board.clearContents(); board.setData(picture(20), forType: .png); let shot = Attach.pasted(board)
        board.clearContents(); board.setData(picture(20), forType: .png); board.setString("글", forType: .string); let words = Attach.pasted(board)
        board.clearContents(); board.writeObjects([one as NSURL, small as NSURL]); let two = Attach.pasted(board)
        check("⌘V: 그림과 파일은 붙이고 글은 글로 둔다", shot.map(\.lastPathComponent) == ["붙여넣은 그림.png"] && words.isEmpty && two.map(\.lastPathComponent) == ["보고서 1.txt", "작은.png"], (shot, words, two))
    }

    private static func daumFiles(_ window: NSWindow) async {
        let d = await open(window), pdf = file("가 나.pdf"), png = file("그림.png", picture(10)), n = (try? Data(contentsOf: png).count) ?? 0
        d.ask("둘 봐 줘", files: [pdf, file("메모.txt"), png])
        check("파일을 붙여 묻는다", await settle("질문 둘 봐 줘 [가 나.pdf 6] [그림.png \(n)] | 답 답: 둘 봐 줘"), seen)
        check("받지 않는 파일은 알린다", d.left == "메모.txt", d.left); await until(5) { !d.working }
        d.ask("그냥"); check("다음 질문에는 파일이 없다", await settle("질문 둘 봐 줘 [가 나.pdf 6] [그림.png \(n)] | 답 답: 둘 봐 줘 | 질문 그냥 | 답 답: 그냥") && d.left.isEmpty, (seen, d.left)); await until(5) { !d.working }
        d.newChat(); await wait(1); d.ask("천천히", files: [pdf]); let up = await until(6) { d.note == "파일 올리는 중" }; d.stop(); await wait(4); seen = await talk()
        check("올리는 중에 중지하면 보내지 않는다", seen.isEmpty && up && !d.working, (up, seen, d.note))
        d.ask("못 올릴 것", files: [pdf]); await until(12) { d.note == "못 보냄" }
        check("올리지 못하면 알리고 Daum의 입력창을 보인다", await page("getComputedStyle(document.querySelector('form')).display") != "none" && d.note == "못 보냄", d.note)
        d.ask("다시"); check("못 보낸 질문의 파일은 따라가지 않는다", await settle("질문 다시 | 답 답: 다시"), seen)
        _ = await page("document.querySelector('input').remove(); '1'"); await until(5) { !d.working }; d.ask("파일", files: [pdf]); await until(8) { d.note == "파일을 못 붙임" }
        check("Daum이 파일을 받지 않으면 알린다", d.note == "파일을 못 붙임", d.note)
    }

    /// 창의 입력창에서 네 곳까지
    private static func files(_ window: NSWindow) async {
        flag("login", true)
        let m = AskModel(); window.setContentSize(NSSize(width: 1332, height: 712)); window.contentView = NSHostingView(rootView: ContentView(model: m, updater: Updater { false }))
        await until(12) { m.freebuff.state == .ready }; await wait(0.5)
        let pdf = file("견적 1.pdf"), png = file("도표.png", picture(30))
        m.basket.add([pdf, png]); await until(5) { m.basket.files.count == 2 }; await wait(0.3)
        m.draft = "비교해 줘"; m.send()
        check("보내면 붙인 것을 비운다", m.basket.files.isEmpty && m.draft.isEmpty)
        await until(20) { m.solar.phase == .done && m.hermes.phase == .done && m.freebuff.turns.last?.elapsed != nil && !m.daum.working }
        let s = log("solar").last, h = log("hermes").last { $0["q"] != nil }, f = log("freebuff").last { $0["q"] != nil }, refs = s?["refs"] as? [String] ?? []
        check("SolarWorks에 작업 폴더에서 본 위치를 준다", s?["q"] as? String == "비교해 줘" && refs.map { ($0 as NSString).lastPathComponent } == ["견적 1.pdf", "도표.png"] && refs.allSatisfy { FileManager.default.fileExists(atPath: WorkDir.of(.solar).appendingPathComponent($0).path) }, s ?? [:])
        let said = h?["q"] as? String ?? "", images = h?["images"] as? [[Any]] ?? []
        check("Hermes에 위치와 그림을 준다", said.hasPrefix("비교해 줘\n\n첨부한 파일:") && said.contains(WorkDir.of(.hermes).path + "/attachments/") && images.count == 1 && images[0][0] as? String == "image/png", h ?? [:])
        let typed = Attach.split(f?["q"] as? String ?? "")
        check("Freebuff에 작업 폴더에서 본 위치를 준다", typed.text == "비교해 줘" && typed.paths.count == 2 && typed.paths.allSatisfy { FileManager.default.fileExists(atPath: WorkDir.of(.freebuff).appendingPathComponent($0).path) }, f ?? [:])
        let page = (try? await m.daum.web.evaluateJavaScript("[...document.querySelectorAll('.aio-chat-msg--user')].map(e => e.textContent).join()")) as? String ?? ""
        check("Daum에 붙인다", page.hasPrefix("비교해 줘 [견적 1.pdf 6] [도표.png"), page)
        let names = [m.solar.given, m.hermes.given, m.freebuff.turns.last?.given ?? []].map { $0.map(\.lastPathComponent) }, asked = [m.solar.question, m.hermes.question, m.freebuff.turns.last?.question ?? ""]
        check("화면의 질문에는 파일이 따로 보인다", names == Array(repeating: ["견적 1.pdf", "도표.png"], count: 3) && asked == Array(repeating: "비교해 줘", count: 3), (names, asked))
        check("답이 만든 파일로 보이지 않는다", m.solar.files.isEmpty && m.hermes.files.isEmpty && m.freebuff.turns.last?.files.isEmpty == true, (m.solar.files, m.hermes.files))
        m.hermes.ask("그냥"); await until(8) { m.hermes.question == "그냥" && m.hermes.phase == .done }
        check("다음 질문에는 파일이 없다", m.hermes.given.isEmpty && m.hermes.history.last?.given.count == 2 && log("hermes").last { $0["q"] != nil }?["q"] as? String == "그냥", m.hermes.given)
        m.hermes.ask("오래", files: []); m.hermes.ask("줄 선 것", files: [pdf]); check("줄 선 질문이 파일을 지닌다", m.hermes.queued.last == Ask("줄 선 것", [pdf]), m.hermes.queued)
        // 끌어 놓기. 창에 끌기를 직접 준다
        let root = window.contentView!, h2 = root.bounds.height
        func spot(_ v: NSView?) -> NSPoint { v.map { $0.convert(NSPoint(x: $0.bounds.midX, y: $0.bounds.midY), to: nil) } ?? .zero }
        func filesAt() -> [Int] { [m.basket.files.count] + m.drafts.map(\.basket.files.count) }
        let places: [(String, NSPoint, [Int])] = [("Hermes의 입력창", spot(Stress.find(root, "Hermes에만")), [0, 0, 1, 0, 0]), ("Daum의 입력창", spot(Stress.find(root, "Daum AI에만")), [0, 0, 0, 1, 0]),
            ("맨 아래 입력창", spot(Stress.find(root)), [1, 0, 0, 0, 0]), ("Daum의 웹 화면", spot(m.daum.web), [1, 0, 0, 0, 0]), ("SolarWorks의 답", NSPoint(x: 150, y: h2 / 2), [1, 0, 0, 0, 0])]
        for (name, p, want) in places {
            let took = Drag.drop([pdf], at: p, on: window); await until(3) { filesAt() == want }
            check("끌어 놓기: \(name)", took && filesAt() == want, (took, p, filesAt())); _ = m.basket.take(); m.drafts.forEach { _ = $0.basket.take() }
        }
        // 글을 쓰고 있는 입력창에 놓아도 경로가 글로 들어가지 않는다
        if let f = Stress.find(root, "Hermes에만") { window.makeFirstResponder(f); await wait(0.4); let took = Drag.drop([pdf], at: spot(f), on: window); await until(3) { filesAt()[2] == 1 }
            check("끌어 놓기: 글을 쓰던 입력창", took && filesAt() == [0, 0, 1, 0, 0] && m.drafts[1].text.isEmpty, (took, filesAt(), m.drafts[1].text)); _ = m.drafts[1].basket.take() }
        // 둥둥이의 입력창에는 파일을 붙이는 단추가 없다
        let plus = Draft(); let w = stage(NSHostingView(rootView: AskField(hint: "", text: .constant(""), running: false, focusCount: 0, basket: plus.basket, attaches: false, send: {}, stop: {})), 420, 80), with = stage(NSHostingView(rootView: AskField(hint: "", text: .constant(""), running: false, focusCount: 0, basket: plus.basket, send: {}, stop: {})), 420, 80)
        await wait(0.5); check("둥둥이의 입력창에는 첨부 단추가 없다", buttons(with).count == buttons(w).count + 1, (buttons(w), buttons(with))); w.close(); with.close()
        await m.close()
    }

    // MARK: SolarWorks와 Hermes

    private static func ask(_ e: AgentEngine, _ q: String, _ s: Double = 6) async -> String {
        e.ask(q); await until(s) { e.question == q && e.phase != .running }
        return e.answer
    }

    /// 두 프로그램에 똑같이 하는 시험
    private static func agent(_ e: AgentEngine) async {
        let who = e.kind == .solar ? "solar" : "hermes"
        flag("login", true)
        check("묻고 답을 받는다", await ask(e, "하나") == "답: 하나" && e.phase == .done, (e.phase, e.answer, e.status))
        _ = await ask(e, "기억 파란기린")
        check("이어서 물으면 앞 말을 안다", await ask(e, "기억?") == "파란기린", (e.phase, e.answer, e.status))
        check("지난 질문과 답이 남는다", e.history.map(\.answer) == ["답: 하나", "답: 기억 파란기린"], e.history.map(\.answer))
        check("답 속의 U+2028, U+0085 문자", await ask(e, "특수", 5) == "줄 안의 \u{2028} 문자와 \u{85} 문자, 그리고 끝", (e.phase, e.answer.debugDescription))
        check("질문 속의 U+2028 문자", await ask(e, "가\u{2028}나", 5) == "답: 가\u{2028}나", (e.phase, e.answer.debugDescription))

        e.ask("셋"); e.ask("넷"); e.ask("다섯")
        check("답하는 중에 물으면 줄을 선다", e.queued.suffix(2) == ["넷", "다섯"], e.queued)          // 앞 답의 파일을 찾는 중이었으면 "셋"도 잠깐 줄을 선다
        await until(15) { e.phase == .done && e.queued.isEmpty && e.question == "다섯" }
        check("줄 선 질문이 차례로 나간다", e.history.suffix(2).map(\.answer) == ["답: 셋", "답: 넷"] && e.answer == "답: 다섯", (e.history.suffix(2).map(\.answer), e.answer))

        e.ask("멈춤"); await until(5) { e.answer == "쓰는 중" }; e.stop()
        check("중지하면 바로 멈춘다", e.phase == .idle && e.status == "중지됨", (e.phase, e.status))
        e.ask("멈춤"); e.ask("그다음 질문"); await until(5) { e.answer == "쓰는 중" }; e.stop(); await until(5) { e.answer == "답: 그다음 질문" }
        check("중지하면 줄 선 질문으로 넘어간다", e.answer == "답: 그다음 질문" && e.queued.isEmpty, (e.phase, e.answer))
        e.ask("앞"); e.ask("뒤 하나"); await until(5) { e.phase == .done }; e.ask("뒤 둘"); await until(8) { e.answer == "답: 뒤 둘" }
        check("답이 끝난 틈에 물어도 순서를 지킨다", e.history.suffix(2).map(\.answer) == ["답: 앞", "답: 뒤 하나"], e.history.suffix(2).map(\.answer))
        check("중지한 뒤에 묻는다", await ask(e, "여섯") == "답: 여섯", (e.phase, e.answer, e.status))
        e.ask("일곱"); e.stop(); e.ask("여덟"); e.stop()
        check("보내자마자 멈추고 다시 묻는다", await ask(e, "아홉") == "답: 아홉", (e.phase, e.answer, e.status))

        e.ask("승인"); let asked = await until(8) { !e.permissions.isEmpty }
        check("승인을 묻는다", asked && e.permissions[0].what.detail == "rm -rf x", e.status)
        if asked { e.reply(e.permissions[0], option: e.permissions[0].options.first { $0.kind == "reject_once" }!.id) }
        await until(5) { e.phase != .running }
        check("거절이 그대로 전해진다", ["결과 no", "답: deny"].contains(e.answer), e.answer)

        _ = await ask(e, "죽기")
        check("답하다가 꺼지면 알려 준다", e.phase == .failed && !e.status.isEmpty, (e.phase, e.status)); print("      안내: \(e.status.debugDescription)")
        check("다시 켜져도 대화가 이어진다", await ask(e, "기억?") == "파란기린", (e.phase, e.answer, e.status))
        let pid = e.helper!.pid; kill(pid, SIGKILL); await wait(0.3)
        check("쉬는 동안 꺼져도 이어진다", await ask(e, "기억?") == "파란기린", (e.phase, e.answer, e.status))

        let t = Date(); _ = await ask(e, "길게 60", 30)
        check("긴 답을 다 받는다", e.phase == .done && e.answer.contains("제목 59") && e.answer.hasSuffix("| 59 | 118 |"), (e.phase, e.answer.count)); print("      \(e.answer.count)자, \(String(format: "%.1f", Date().timeIntervalSince(t)))초")

        e.newChat(); check("새 대화는 비어 있다", e.history.isEmpty && e.question.isEmpty && e.phase == .idle)
        check("새 대화는 앞 말을 모른다", await ask(e, "기억?") == "없음", e.answer)
        let last = e.helper!.pid; e.ask("멈춤"); await until(5) { e.answer == "쓰는 중" }; let s = Date(); await e.quit()
        check("답하는 중에 앱을 닫아도 프로그램이 남지 않는다", gone(last) && Date().timeIntervalSince(s) < 2.6, Date().timeIntervalSince(s)); await wait(0.3)
        check("켠 프로그램이 모두 스스로 끝났다", log(who).contains { $0["bye"] as? Int == Int(last) } && log(who).compactMap { $0["start"] as? Int }.allSatisfy { gone(pid_t($0)) }, log(who).filter { $0["start"] != nil || $0["bye"] != nil })
    }

    private static func hermes() async {
        let e = AgentEngine(.hermes)
        check("모델 이름을 알려 준 값으로 바꾼다", await ask(e, "하나") == "답: 하나" && ModelChoice.name(e.model) == "Solar Mini 4.5", e.model)
        flag("hang-initialize", true); let two = AgentEngine(.hermes); _ = await ask(two, "하나", 20)
        check("켜지지 않으면 기다리다 알려 준다", two.phase == .failed && two.status.contains("응답하지 않습니다"), (two.phase, two.status)); flag("hang-initialize", false)
        check("그다음 질문에서 다시 켠다", await ask(two, "둘") == "답: 둘", (two.phase, two.status))
        _ = await ask(e, "기억 초록고래"); e.ask("먹통"); await wait(0.5); e.stop()
        check("중지에도 답하지 않으면 다시 켜서 이어 간다", await ask(e, "기억?", 25) == "초록고래", (e.phase, e.answer, e.status))
        _ = await ask(e, "늦은 승인"); check("Hermes가 스스로 거절하면 승인 카드를 치운다", e.answer == "시간이 지나 거절함" && e.permissions.isEmpty, (e.answer, e.permissions.count))
        _ = await ask(e, "도구 99"); check("도구를 한도 안에서 쓰면 끝까지 한다", e.answer == "도구 99번 씀" && e.tools.count == 99 && !e.tired, (e.answer, e.tools.count, e.tired))
        _ = await ask(e, "도구 0"); check("한도까지 쓰면 멈추고 한 일을 정리하게 한다", e.phase == .done && e.answer == "정리함" && e.tools.count == AgentEngine.enough && e.tired && e.status.contains("100번 써서 멈췄습니다"), (e.phase, e.answer, e.tools.count, e.status))
        check("이어서 하면 같은 대화를 이어 간다", await ask(e, "기억?") == "초록고래" && !e.tired && e.history.last?.status.contains("멈췄습니다") == true, (e.answer, e.status))
        flag("stubborn", true); _ = await ask(e, "도구 0"); check("정리하라고 해도 도구를 계속 쓰면 그만두게 한다", e.phase == .done && e.answer.isEmpty && e.tools.count == AgentEngine.enough + 10 && e.tired, (e.phase, e.answer, e.tools.count, e.status)); flag("stubborn", false)
        flag("numb", true); _ = await ask(e, "도구 0", 8); check("멈추라는 말에 답이 없으면 기다리지 않는다", e.phase == .idle && e.tools.count == AgentEngine.enough, (e.phase, e.tools.count, e.status)); flag("numb", false)
        check("그 뒤에도 같은 대화를 이어 간다", await ask(e, "기억?", 25) == "초록고래", (e.phase, e.answer, e.status))
        kill(e.helper!.pid, SIGKILL); await wait(0.3); flag("forget", true)
        check("지난 대화를 불러오지 못하면 알려 준다", await ask(e, "기억?") == "없음" && e.status.contains("새 대화로 답했습니다"), (e.answer, e.status)); flag("forget", false)
        await e.quit(); await two.quit()

        flag("no-model", true); let new = AgentEngine(.hermes), w = stage(NSHostingView(rootView: AnswerPane(service: .hermes, engine: new, draft: Draft()).frame(width: 372, height: 700).background(Color.white)))
        new.ask("고르면 갈 질문"); new.ask("그다음 질문"); await until(8) { new.phase == .failed }; await wait(0.4)
        check("모델을 고르지 않았으면 고르는 법을 알리고, 줄 선 질문은 기다린다", new.needsModel?.hasSuffix("/Tests/fake/hermes model") == true && new.status.contains("모델을 아직 고르지 않았습니다") && new.queued == ["그다음 질문"], (new.needsModel as Any, new.status, new.queued))
        let at = buttons(w); Handoff.copied = ""; if at.count > 3 { click(w, at[2]) }; await wait(0.3); check("명령을 복사하고 터미널을 연다", Handoff.copied == new.needsModel && Handoff.terminals == 1, (Handoff.copied, Handoff.terminals, at))
        flag("no-model", false); if at.count > 3 { click(w, at[3]) }; await until(12) { new.answer == "답: 그다음 질문" }
        check("고르고 다시 물으면 차례로 답한다", new.needsModel == nil && new.answer == "답: 그다음 질문" && new.history.map(\.answer) == ["답: 고르면 갈 질문"], (new.history.map(\.status), new.answer, new.status)); w.orderOut(nil); await new.quit()
        check("다른 오류는 그대로 보인다", !["Internal error", "401: User not found", "Hermes가 꺼졌습니다. 다시 물으면 새로 켭니다."].contains(where: AgentEngine.lacksModel))
        let none = AgentEngine(.hermes); setenv("STRESS_HERMES", "/없는/프로그램", 1); _ = await ask(none, "하나", 5)
        check("실행할 수 없으면 실패로 알려 준다", none.phase == .failed, (none.phase, none.status)); await none.quit()
    }

    private static func solar() async {
        let e = AgentEngine(.solar)
        _ = await ask(e, "하나"); let temp = FileManager.default.temporaryDirectory, mine = ((try? FileManager.default.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil)) ?? []).filter { $0.lastPathComponent.hasPrefix("askall-\(getpid())-") }
        let kept = mine.flatMap { (try? FileManager.default.contentsOfDirectory(atPath: $0.path)) ?? [] }; check("서버가 켜지면 접속 키를 디스크에 남기지 않는다", e.answer == "답: 하나" && kept == ["server.sh"], (e.answer, kept))
        _ = await ask(e, "오류"); check("프로그램이 보낸 오류를 그대로 보여 준다", e.phase == .failed && e.status == "이번 달 무료 한도를 다 썼습니다", (e.phase, e.status))
        _ = await ask(e, "문서"); await until(3) { !e.files.isEmpty }
        check("만든 문서를 내려받는다", e.files.map(\.lastPathComponent) == ["보고서 1.html"], e.files)
        _ = await ask(e, "기억 노란여우")
        let server = pid_t(log("server").last!["start"] as! Int); kill(server, SIGKILL); await wait(0.3)
        check("서버만 꺼져도 다시 띄워 이어 간다", await ask(e, "기억?") == "노란여우", (e.phase, e.answer, e.status))
        check("하위 에이전트의 보고까지 기다린다", await ask(e, "하위") == "맡겼습니다\n\n보고: 끝났습니다" && e.phase == .done, (e.phase, e.answer))
        check("보고 뒤에 할 말이 없으면 끝낸다", await ask(e, "하위 조용히") == "맡겼습니다" && e.phase == .done, (e.phase, e.answer, e.status))
        _ = await ask(e, "배경"); let early = e.answer; await until(4) { e.answer.contains("보고") && e.phase == .done }
        check("배경 명령은 기다리지 않고, 결과가 오면 덧붙인다", early == "맡겼습니다" && e.answer == "맡겼습니다\n\n보고: 끝났습니다", (early, e.answer))
        flag("drop-stream", true); check("답하는 중에 연결이 끊기면 다시 잇는다", await ask(e, "끊김 시험", 8) == "답: 끊김 시험" && e.phase == .done, (e.phase, e.answer, e.status))
        let before = log("solar").filter { $0["q"] as? String == "한 번만" }.count; flag("drop-post", true); _ = await ask(e, "한 번만", 8)
        await wait(0.3); check("보내다가 끊기면 다시 보내지 않고 알려 준다", before == 0 && log("solar").filter { $0["q"] as? String == "한 번만" }.count == 1 && e.phase == .failed, (e.phase, e.answer, e.status))
        check("그다음 질문은 이어진다", await ask(e, "기억?") == "노란여우", (e.phase, e.answer, e.status))
        _ = await ask(e, "로그인 풀림"); check("답하다가 로그인이 풀리면 로그인 단추가 나온다", e.phase == .failed && !e.signedIn, (e.phase, e.signedIn)); await e.quit()

        flag("login", false); let n = AgentEngine(.solar); _ = await ask(n, "하나")
        check("로그인하지 않았으면 알려 준다", n.phase == .failed && n.needsLogin && n.status.contains("로그인"), (n.phase, n.needsLogin, n.status))
        flag("login-never", true); n.signIn(); await until(5) { n.signInCode != nil }
        check("확인 코드를 보여 준다", n.signInCode == "ABCD-EFGH" && n.signInURL?.absoluteString == "https://example.com/device", (n.signInCode ?? "", n.status))
        n.ask("로그인 중에 물음"); n.cancelSignIn(); await until(5) { !n.signingIn && n.phase != .running }
        check("로그인을 취소할 수 있다", !n.signingIn && n.signInCode == nil && n.needsLogin, (n.signingIn, n.status)); flag("login-never", false); n.newChat()
        n.ask("둘"); n.ask("둘 다음"); await until(8) { n.phase == .failed }; n.signIn(); await until(8) { n.phase == .done && n.question == "둘 다음" }
        check("로그인하면 못 보낸 질문과 줄 선 질문을 차례로 보낸다", n.signedIn && !n.needsLogin && n.question == "둘 다음" && n.answer == "답: 둘 다음" && n.history.map(\.answer) == ["답: 둘"], (n.phase, n.question, n.answer, n.history.map(\.answer), n.queued))
        _ = await ask(n, "기억 하얀곰"); flag("login", false); await n.helper!.close().value; unsetenv("STRESS_NOKEY")
        _ = await ask(n, "기억?"); check("로그인이 풀려도 키가 있으면 이어 간다", n.answer == "하얀곰" && !n.signedIn && log("solar").last { $0["start"] != nil }!["key"] as? Bool == true, (n.phase, n.answer, n.status))
        await n.quit(); await wait(0.5)
        check("서버가 남지 않는다", log("server").compactMap { $0["start"] as? Int }.allSatisfy { gone(pid_t($0)) })
        let left = (try? FileManager.default.contentsOfDirectory(atPath: NSTemporaryDirectory()))?.filter { $0.hasPrefix("askall-\(getpid())-") } ?? []
        check("임시 폴더가 남지 않는다", left.isEmpty, left)
    }

    // MARK: Freebuff

    private static func made() -> Freebuff { let f = Freebuff(); f.view.setFrameSize(NSSize(width: 340, height: 640)); return f }
    private static func got() -> [String] { log("freebuff").compactMap { $0["q"] as? String } }
    private static func has(_ k: String) -> Int { log("freebuff").filter { $0[k] != nil }.count }
    private static func sent(_ f: Freebuff, _ q: String) async { await until(8) { got().last == q }; await wait(0.4); await until(5) { f.state == .ready } }

    private static func leftover() -> [Int] { log("freebuff").compactMap { $0["start"] as? Int }.filter { !gone(pid_t($0)) } }

    private static func freebuff() async {
        let f = made(); f.start(); f.ask("켜지기 전에 멈출 질문"); f.stop()
        check("켜진다", await until(12) { f.state == .ready }, f.state); await wait(0.5)
        check("켜지는 중에 중지하면 보내지 않는다", got().isEmpty && !f.busy && f.turns.map(\.question) == ["켜지기 전에 멈출 질문"] && f.turns.last?.status == "보내지 않았습니다", (got(), f.turns))
        _ = try? await f.view.evaluateJavaScript("term.textarea.dispatchEvent(new FocusEvent('focus')); term.textarea.dispatchEvent(new FocusEvent('blur')); 1"); await wait(0.2)
        f.ask("첫째 줄\n둘째 줄 `코드` $HOME \u{1b}[31m"); f.ask("앞 답 뒤에 보낼 질문")
        await sent(f, "앞 답 뒤에 보낼 질문")
        check("줄바꿈이 든 질문과 줄 선 질문을 차례로 보낸다", got() == ["첫째 줄\n둘째 줄 `코드` $HOME [31m", "앞 답 뒤에 보낼 질문"], got())
        check("답이 끝난 뒤에 보냈다", log("freebuff").allSatisfy { $0["busy"] as? Bool != true })
        for q in ["!touch 위험", "/logout", "exit"] { f.ask(q); await sent(f, "질문: " + q) }
        check("명령처럼 생긴 질문도 질문으로 들어간다", got().suffix(3) == ["질문: !touch 위험", "질문: /logout", "질문: exit"] && has("shell") == 0 && has("command") == 0, log("freebuff").suffix(4))
        let long = String(repeating: "긴 글 ", count: 900) + "끝"; f.ask(long); await sent(f, long)
        check("2,000자가 넘는 질문", got().last == long, got().last?.count ?? 0)
        f.ask("오래 걸리는 질문"); await until(5) { f.state == .running }; f.ask("그다음 질문"); f.stop(); await sent(f, "그다음 질문")
        check("중지하면 멈추고 줄 선 질문으로 넘어간다", has("stop") == 1 && got().suffix(2) == ["오래 걸리는 질문", "그다음 질문"] && f.state == .ready, (f.state, got().suffix(2).map { $0.prefix(20) }))
        var before = "그다음 질문"
        for i in 0..<5 {
            await wait(1.6)          // 앞 답이 정리된 뒤라야 바로 보낸다
            let t = Date(); f.ask("보내다가 멈출 질문"); await wait(0.1); f.stop(); if Date().timeIntervalSince(t) < 0.14 { break }
            await wait(2); before = "사이 질문 \(i)"; f.ask(before); await sent(f, before)          // 컴퓨터가 바빠 늦게 멈췄으면 이미 보낸 뒤다. 다시 해 본다
        }
        await wait(1.8)
        check("보내는 도중에 중지하면 보내지 않고 입력줄도 비운다", got().last == before && f.state == .ready, (f.state, got().last?.prefix(20) ?? "", before))
        let q = "누르자마자 멈출 오래 걸리는 질문", stops = has("stop"); f.ask(q); await until(5) { got().last == q }; f.stop(); await until(4) { has("stop") > stops && f.state == .ready }
        check("보내자마자 중지해도 멈춘다", has("stop") == stops + 1 && f.state == .ready, (f.state, log("freebuff").suffix(2)))
        flag("fb-stuck", true); f.ask("입력줄에 남을 질문"); await until(8) { f.note == "못 보냄" }; let told = f.note; flag("fb-stuck", false)
        f.ask("그다음에 갈 질문"); await sent(f, "그다음에 갈 질문")
        check("질문이 입력줄에 남으면 알려 주고, 다음 질문은 막히지 않는다", told == "못 보냄" && got().suffix(2) == [q, "그다음에 갈 질문"] && f.note.isEmpty, (told, f.state, f.note, log("freebuff").suffix(4)))
        f.ask("오래 걸리는 질문 둘"); await until(5) { f.state == .running }
        f.newChat(); f.ask("새 대화 질문"); await until(8) { got().last == "새 대화 질문" }
        check("새 대화를 연 다음 묻는다", log("freebuff").suffix(2).first?["new"] != nil && got().last == "새 대화 질문", log("freebuff").suffix(3))
        await sent(f, "새 대화 질문"); f.ask("죽기"); await until(5) { f.state == .off }
        check("꺼지면 알려 준다", f.state == .off, f.state)
        f.ask("다시 켜서 물음"); await until(12) { got().last == "다시 켜서 물음" }
        check("다시 물으면 켜서 대화를 이어 간다", got().last == "다시 켜서 물음" && log("freebuff").last { $0["start"] != nil }!["args"] as? [String] == ["--continue"], log("freebuff").suffix(3))
        await sent(f, "다시 켜서 물음"); let s = Date(); await f.close()
        check("닫으면 세션을 반납하고 끝난다", has("bye") == 1 && has("killed") == 0 && Date().timeIntervalSince(s) < 2, (Date().timeIntervalSince(s), log("freebuff").suffix(3)))
        check("켠 프로그램이 남지 않는다", leftover().isEmpty, leftover())
    }

    private static func shows(_ f: Freebuff) -> [String] { f.turns.map { $0.question + " → " + $0.answer + ($0.status.isEmpty ? "" : " [\($0.status)]") } }
    private static func rest(_ f: Freebuff, _ n: Int) async { await until(9) { !f.busy && f.waiting.isEmpty && f.turns.count == n && f.turns.last?.elapsed != nil } }

    /// 다른 칸과 같은 모양으로 보이는 대화
    private static func freebuffView() async {
        func seen() -> [String] { shows(f) }; func rest(_ n: Int) async { await Checks.rest(f, n) }
        let f = made(); f.start(); await until(12) { f.state == .ready }

        f.ask("exit"); let first = (seen(), f.busy); await rest(1)
        check("묻자마자 질문이 보인다", first == (["exit →  [생각하는 중…]"], true), first)
        check("답이 앱의 글로 보인다", seen() == ["exit → 답: 질문: exit"] && !f.busy && !f.shown, (seen(), f.busy, f.shown))
        f.ask("파일 하나 만들어줘"); f.ask("권해 줄 것은?"); let line = (seen().last, f.waiting); await rest(3); await wait(0.3)
        check("줄 선 질문은 기다리는 것으로 보인다", line == ("파일 하나 만들어줘 →  [생각하는 중…]", ["권해 줄 것은?"]), line)
        check("쓴 도구와 만든 파일을 붙인다", f.turns.count == 3 && f.turns[1].tools.map(\.title) == ["write_file: 메모.html"] && f.turns[1].files.map(\.lastPathComponent) == ["메모.html"], f.turns.map { ($0.tools.map(\.title), $0.files) })
        check("답마다 걸린 시간이 있다", f.turns.allSatisfy { (1...4).contains($0.elapsed ?? 0) }, f.turns.map(\.elapsed))
        check("권하는 질문을 보인다", f.talk.next == [.init(label: "권한 질문", prompt: "권한 질문의 긴 글")], f.talk.next)
        f.ask("같은 질문"); await rest(4); f.ask("같은 질문"); let twice = seen().count; await rest(5)
        check("같은 질문을 또 해도 따로 보인다", twice == 5 && seen().suffix(2) == ["같은 질문 → 답: 같은 질문", "같은 질문 → 답: 같은 질문"], seen())
        f.ask("고장 난 질문"); await until(8) { f.turns.last?.failed == true && !f.busy }
        check("freebuff가 알리는 문제를 보인다", seen().last == "고장 난 질문 → 답: 고장 난 질문 [사용할 수 없는 모델입니다]" && !f.busy, (seen().last as Any, f.busy))

        f.ask("오래 걸리는 질문"); await until(5) { f.state == .running }; f.ask("빼낼 질문"); let before = f.waiting; f.drop(0)
        check("기다리는 질문을 뺄 수 있다", before == ["빼낼 질문"] && f.waiting.isEmpty && f.note.isEmpty, (before, f.waiting, f.note))
        f.stop(); await until(5) { !f.busy }; await wait(0.6); check("중지한 답은 그렇게 적힌다", seen().last == "오래 걸리는 질문 →  [중지됨]" && f.turns.last?.failed == false && !got().contains("빼낼 질문"), seen().last as Any)
        f.newChat(); let empty = f.turns.isEmpty && f.talk.next.isEmpty; f.ask("새 대화 질문"); await rest(1)
        check("새 대화는 비우고 시작한다", empty && seen() == ["새 대화 질문 → 답: 새 대화 질문"], (empty, seen()))
        f.ask("빈 답"); await until(12) { f.turns.last?.status == FreebuffChat.unfinished }; check("답 없이 끝나면 그렇게 적는다", seen().last == "빈 답 →  [답이 끝나지 않았습니다]" && !f.busy, seen().last as Any)
        await f.close(); check("켠 프로그램이 남지 않는다", leftover().isEmpty, leftover())
    }

    /// 광고, 뒤에 있는 터미널, 답하는 중에 꺼졌을 때
    private static func freebuffFront() async {
        func js(_ s: String) async -> String { "\((try? await f.view.evaluateJavaScript(s)) ?? "없음")" }
        func seen() -> [String] { shows(f) }; func rest(_ n: Int) async { await Checks.rest(f, n) }
        let f = made(); f.start(); await until(12) { f.state == .ready }

        f.ask("첫 질문"); await rest(1); check("광고가 없으면 보이지 않는다", f.ads.isEmpty, f.ads); flag("fb-ad", true); f.ask("광고가 붙을 질문"); await until(6) { !f.ads.isEmpty }; await rest(2)
        let ad = f.ads.first?.rows ?? []
        check("광고를 글 그대로 보인다", f.ads.count == 1 && ad.map { $0.map(\.t) } == [["Get the Test app", "Ad"], ["The best way to test, on"], ["Mac and Linux."], ["Get it free", "example.com"]], ad)
        check("광고의 제목, 단추, 주소를 알아본다", ad.count == 4 && ad[0][0].bold && ad[0][1].right && ad[3][0].button && ad[3][1].link && !ad[3][1].button && ad[1][0].look == 0, ad)
        if ad.count == 4 {
            let row = Int(await js("[...Array(term.rows).keys()].find(y => text(y).includes('Get it free')) + 1")) ?? 0; f.press(ad[3][1], of: f.ads[0]); await until(3) { has("click") == 1 }
            check("광고를 누르면 freebuff의 그 자리를 누른다", log("freebuff").last?["click"] as? [Int] == [ad[3][1].x, row] && ad[3][1].y == row, (log("freebuff").last as Any, ad[3][1], row))
            flag("fb-ad", false); f.ask("광고가 빠질 질문"); await until(6) { f.ads.isEmpty }; await rest(3); f.press(ad[3][1], of: .init(rows: ad, offer: false)); await wait(0.4)
            check("사라진 광고는 누르지 않는다", f.ads.isEmpty && has("click") == 1, (f.ads, has("click")))
        }

        flag("fb-offer", true); f.ask("제안이 붙을 질문, 안내도"); await until(6) { !f.ads.isEmpty }; await rest(4); let clicks = has("click"), offer = f.ads.first
        check("작업 제안을 알아보고, 답에는 안내만 붙인다", offer?.offer == true && offer?.rows.map { $0.map(\.t) } == [["Acme", "SPONSORED"], ["Add Acme to this repo"], ["[ Set it up ]", "Not now"]] && seen().last == "제안이 붙을 질문, 안내도 → 답: 제안이 붙을 질문, 안내도 [Ended your previous session.]" && f.turns.last?.elapsed != nil, (offer as Any, seen().last as Any))
        if let offer, offer.rows.count == 3 { f.press(offer.rows[2][0], of: offer); await wait(0.4); check("제안은 대신 누르지 않고 freebuff 화면을 꺼낸다", f.shown && has("click") == clicks, (f.shown, has("click"))); f.toggle() }
        flag("fb-offer", false)

        // 터미널
        _ = await js("window.old = 1; location.href = 'https://example.com/'; 1"); await wait(0.4); let stay = (f.view.url?.lastPathComponent, await js("window.old"))
        check("터미널 자리에 다른 화면이 열리지 않는다", stay == ("terminal.html", "1") && f.state == .ready, stay)
        _ = await js("box.insertAdjacentHTML('beforeend', '<img id=\"bad\" src=\"x.png\" onerror=\"window.hit = 1\">'); fetch('https://example.com/').then(() => { window.sent = 1 }, () => { window.sent = 0 }); 1"); await wait(0.5)
        let bad = await js("window.hit + ' ' + window.sent"); check("터미널에 끼어든 글은 스크립트를 돌리거나 접속하지 못한다", bad == "undefined 0", bad); _ = await js("document.getElementById('bad').remove(); 1")
        let quiet = "term.textarea.disabled + ' ' + getComputedStyle(box).pointerEvents"; let back = await js(quiet)
        f.toggle(); await wait(0.2); let open = await js(quiet), on = f.shown; f.toggle(); await wait(0.2); let again = await js(quiet)
        check("뒤에 있는 터미널은 글자와 마우스를 받지 않는다", back == "true none" && again == back && !f.shown, (back, again)); check("단추로 꺼내면 받는다", on && open == "false auto", (on, open))
        f.toggle(); f.ask("꺼내 놓고 물음"); check("아래에서 물으면 대화로 돌아간다", !f.shown); await rest(5)
        _ = await js("post('in', '/model'); 1"); await wait(0.3); _ = await js("post('in', '\\r'); 1"); await until(4) { f.shown }; let came = (f.shown, f.state)
        _ = await js("post('in', '\\r'); 1"); await until(4) { !f.shown }; check("골라야 하는 화면은 저절로 나왔다가 들어간다", came == (true, .other) && !f.shown && f.state == .ready, (came, f.shown, f.state))

        // 꺼졌을 때와 대화를 읽지 못할 때
        f.ask("죽기"); await until(6) { f.state == .off }; await wait(0.4); let died = seen().last; f.ask("다시 켜서 물음"); await until(12) { got().last == "다시 켜서 물음" }; await rest(7)
        check("답하는 중에 꺼지면 알려 준다", died == "죽기 →  [freebuff가 꺼졌습니다]", died as Any)
        check("다시 켜도 앞의 대화가 남는다", seen().first == "첫 질문 → 답: 첫 질문" && seen().suffix(2) == ["죽기 →  [답이 끝나지 않았습니다]", "다시 켜서 물음 → 답: 다시 켜서 물음"], seen())
        flag("fb-mute", true); f.ask("옮길 수 없는 질문"); f.ask("그래도 갈 질문"); await sent(f, "그래도 갈 질문"); check("대화를 읽지 못해도 줄 선 질문은 간다", got().suffix(2) == ["옮길 수 없는 질문", "그래도 갈 질문"], got().suffix(2))
        await until(9) { f.shown }; check("대화를 읽지 못하면 알리고 터미널을 꺼낸다", f.shown && f.turns.last?.status.contains("freebuff 화면") == true && !f.busy, (f.shown, seen())); flag("fb-mute", false)
        await f.close(); check("켠 프로그램이 남지 않는다", leftover().isEmpty, leftover())
    }

    /// 다른 곳에서 쓰는 중, 로그인 전, 꺼짐, 미설치
    private static func freebuffBlocked() async {
        setenv("STRESS_FIRST", "1", 1); let one = made(); one.start(); await until(5) { one.state == .starting }; await until(12) { one.state == .off }; one.ask("켜면 갈 질문"); await wait(0.6)
        check("처음에는 알려 주고, 켜기 전에는 실행하지 않는다", !one.agreed && one.state == .off && has("start") == 0, (one.agreed, one.state, has("start")))
        one.agree(); await until(12) { got().last == "켜면 갈 질문" }; check("켜면 기다리던 질문을 보낸다", got() == ["켜면 갈 질문"], got()); await sent(one, "켜면 갈 질문"); await one.close()
        check("다음부터는 묻지 않고 켠다", made().agreed); unsetenv("STRESS_FIRST"); try? FileManager.default.removeItem(at: dir.appendingPathComponent("freebuff.log"))

        flag("fb-taken", true); let g = made(); g.start(); await until(12) { g.state == .ready }; g.ask("뺏지 말 것")
        check("다른 곳에서 쓰면 먼저 묻는다", await until(8) { g.state == .taken } && g.note == "확인 필요", (g.state, g.note)); await wait(1.5)
        check("저절로 가져오지 않는다", log("freebuff").allSatisfy { $0["take_over"] == nil })
        g.giveUp(); await until(5) { g.state == .ready }; check("취소하면 그대로 둔다", log("freebuff").last { $0["take_over"] != nil }!["take_over"] as? Bool == false && g.state == .ready, (g.state, log("freebuff").suffix(2)))
        g.ask("가져와도 됨"); await until(8) { g.state == .taken }; g.takeOver(); await until(5) { got().last == "가져와도 됨" }
        check("여기서 쓰기를 누르면 보낸다", got().last == "가져와도 됨", got().last ?? ""); flag("fb-taken", false)
        g.ask("오래 걸리는 질문"); await until(8) { g.state == .running && got().last == "오래 걸리는 질문" }; let u = Date(); await g.close()
        check("답하는 중에 닫아도 반납하고 끝난다", has("bye") == 1 && Date().timeIntervalSince(u) < 3, (Date().timeIntervalSince(u), log("freebuff").suffix(3)))

        flag("fb-login", true); let l = made(); l.start(); await until(12) { l.state == .login }; l.ask("로그인 뒤에 갈 질문"); await wait(0.5)
        check("로그인 전에는 기다린다", l.state == .login && l.note == "로그인 필요" && got().last != "로그인 뒤에 갈 질문", (l.state, l.note))
        l.signIn(); check("로그인하면 보낸다", await until(8) { got().last == "로그인 뒤에 갈 질문" }, got().last ?? ""); flag("fb-login", false)
        await sent(l, "로그인 뒤에 갈 질문"); let starts = has("start"); l.webViewWebContentProcessDidTerminate(l.view); await until(8) { has("start") > starts }
        check("터미널 화면이 꺼지면 다시 켠다", await until(8) { l.state == .ready } && has("start") == starts + 1, l.state); await l.close()

        flag("fb-deaf", true); let d = made(); d.start(); await until(12) { log("freebuff").last?["start"] != nil }; await wait(0.3); let v = Date(); await d.close()
        check("말을 듣지 않으면 강제로 끈다", gone(pid_t(log("freebuff").last { $0["start"] != nil }!["start"] as! Int)) && Date().timeIntervalSince(v) < 5, Date().timeIntervalSince(v)); flag("fb-deaf", false)
        setenv("STRESS_FREEBUFF", "/없는/프로그램", 1); let n = made(); n.ask("하나"); check("설치되어 있지 않으면 알려 준다", await until(5) { n.state == .missing }, n.state)
        check("켠 프로그램이 하나도 남지 않는다", leftover().isEmpty, leftover())
    }

    /// 세션이 반납된 뒤에 물었을 때
    private static func freebuffReleased() async {
        func retries() -> [Bool] { log("freebuff").compactMap { $0["retry"] as? Bool } }
        flag("fb-released", true); let f = made(); f.start(); await until(12) { f.state == .ready }
        var out = false; let eye = f.$shown.sink { if $0 { out = true } }; f.ask("반납된 뒤의 질문"); await until(20) { f.turns.last?.answer == "답: 반납된 뒤의 질문" && !f.busy }; eye.cancel()
        check("반납된 세션은 새로 열어 질문을 보낸다", got() == ["반납된 뒤의 질문"] && shows(f) == ["반납된 뒤의 질문 → 답: 반납된 뒤의 질문"], (got(), shows(f)))
        check("한 번만 누르고, 여는 동안 터미널을 꺼내지 않는다", retries() == [true] && !out, (retries(), out)); await f.close()

        flag("fb-refused", true); let g = made(); g.start(); await until(12) { g.state == .ready }; g.ask("열리지 않는 질문"); await until(8) { g.shown }; await wait(1)
        check("그래도 열리지 않으면 되풀이하지 않고 freebuff 화면을 보인다", g.shown && retries() == [true, true] && g.state == .other, (g.shown, retries(), g.state))
        flag("fb-refused", false); g.newChat(); g.ask("새 대화의 질문"); await until(25) { g.turns.last?.answer == "답: 새 대화의 질문" && !g.busy }
        check("거기서 새 대화로 물으면 그 질문만 보낸다", got().last == "새 대화의 질문" && !got().contains("열리지 않는 질문") && shows(g) == ["새 대화의 질문 → 답: 새 대화의 질문"], (got(), shows(g))); await g.close()

        let h = made(); h.start(); await until(12) { h.state == .ready }; h.ask("그만둘 질문"); await until(8) { retries().count >= 4 }; await wait(0.8); h.stop(); await until(5) { h.state == .ready }
        check("여는 동안 중지하면 보내지 않는다", h.state == .ready && !got().contains("그만둘 질문") && retries().last == false, (h.state, got(), retries())); await h.close(); flag("fb-released", false)

        flag("fb-taken", true); let t = made(); t.start(); await until(12) { t.state == .ready }; t.ask("앞 질문"); await until(8) { t.state == .taken }; flag("fb-taken", false); await wait(1.6)
        t.newChat(); t.ask("뒤 질문"); await until(6) { log("freebuff").contains { $0["take_over"] as? Bool == false } }; await wait(1)
        check("다른 곳에서 쓰는 중에 새 대화로 물어도 가져오지 않고, 새 질문을 버리지 않는다", !log("freebuff").contains { $0["take_over"] as? Bool == true } && t.turns.last?.question == "뒤 질문", (log("freebuff").suffix(4), t.turns.map(\.question))); await t.close()
        check("켠 프로그램이 하나도 남지 않는다", leftover().isEmpty, leftover())
    }

    // MARK: Daum

    private static var web: WKWebView!, seen = ""
    private static func open(_ window: NSWindow) async -> Daum { let d = Daum(); web = d.web; window.contentView = web; d.start()
        for _ in 0..<100 { if await page("String(!!document.querySelector('textarea'))") == "true" { break }; await wait(0.1) }
        return d
    }
    private static func page(_ js: String) async -> String { (try? await web.evaluateJavaScript(js)) as? String ?? "" }
    private static func talk() async -> String { await page("[...document.querySelectorAll('[class^=aio-chat-msg]')].map(e => (e.className.includes('user') ? '질문 ' : e.className.includes('error') ? '오류 ' : '답 ') + (e.className.includes('user') ? e.textContent : e.firstChild.data.trim())).join(' | ')") }
    private static func settle(_ want: String, _ s: Double = 12) async -> Bool {
        let end = Date().addingTimeInterval(s)
        while Date() < end { seen = await talk(); if seen == want { return true }; await wait(0.2) }
        return false
    }

    private static func daum(_ window: NSWindow) async {
        let d = await open(window)
        check("입력창과 윗줄을 숨긴다", await page("getComputedStyle(document.querySelector('form')).display + getComputedStyle(document.querySelector('.aio-chat-topbar')).display") == "nonenone")
        d.menu(); await wait(0.3); check("Daum의 메뉴는 단추로 연다", await page("document.body.dataset.menu ?? '없음'") == "1")
        d.ask("1+1은 & 둘?"); check("새 대화로 묻는다", await settle("질문 1+1은 & 둘? | 답 답: 1+1은 & 둘?"), seen)
        d.ask("이어서 <b>\"따옴표\"</b>\n줄바꿈"); d.ask("셋째")
        check("앞 답을 기다렸다가 차례로 잇는다", await settle("질문 1+1은 & 둘? | 답 답: 1+1은 & 둘? | 질문 이어서 <b>\"따옴표\"</b>\n줄바꿈 | 답 답: 이어서 <b>\"따옴표\"</b>\n줄바꿈 | 질문 셋째 | 답 답: 셋째", 15), seen)
        await until(4) { d.note.isEmpty }; check("다 보내면 안내가 사라진다", d.note.isEmpty, d.note)
        let line = await page("[...document.querySelectorAll('aurora-ui')].map(e => getComputedStyle(e.shadowRoot.querySelector('p')).lineHeight).join()"); check("답마다 앱의 모양을 입힌다", line == "19.5px,19.5px,19.5px", line)

        // 1초가 지나면 앱이 부른 스크립트에 딸려 온 "사람이 눌렀다"는 표시가 사라져, 페이지가 스스로 하는 것과 같아진다
        _ = await page("setTimeout(() => { for (const x of ['#out', '#same']) document.querySelector(x).click(); open('https://example.com/ad'); location.href = 'mailto:a@example.com'; }, 1500); ''")
        await wait(2.4); check("사람이 누르지 않으면 브라우저를 열지 않는다", Browser.opened.isEmpty && d.place.isEmpty, (Browser.opened, d.place))
        let s = stage(web, 700, 700); await wait(0.3)
        for (x, want, name) in [("#out", "https://example.com/a?b=1", "새 창으로 열리는 링크는 브라우저로"), ("#same", "https://example.com/same", "다른 곳으로 가는 링크도 브라우저로"), ("#pop", "https://example.com/pop", "스크립트로 여는 창도 브라우저로")] {
            let at = await page("document.querySelector('\(x)').scrollIntoView({ block: 'center' }); (r => (r.x + r.width / 2) + ' ' + (r.y + r.height / 2))(document.querySelector('\(x)').getBoundingClientRect())").split(separator: " ").compactMap { Double($0) }
            guard at.count == 2 else { check(name, false, at); continue }
            click(s, CGPoint(x: at[0], y: at[1])); check(name, await until(3) { Browser.opened.last == want }, Browser.opened)
        }
        window.contentView = web; s.orderOut(nil); check("대화 화면은 그대로다", await talk().contains("셋째"))

        func streaming(_ q: String) async -> Bool { await page("String([...document.querySelectorAll('.is-streaming')].some(e => e.textContent.includes('\(q)')))") == "true" }
        d.ask("오래 하나"); for _ in 0..<40 { if await streaming("오래 하나") { break }; await wait(0.1) }
        d.ask("그다음 질문"); await wait(0.8); let waiting = d.note; d.stop(); _ = await settle("", 0.3)
        for _ in 0..<40 { seen = await talk(); if seen.hasSuffix("질문 그다음 질문 | 답 답: 그다음 질문") { break }; await wait(0.1) }
        check("중지하면 멈추고 줄 선 질문으로 넘어간다", waiting == "대기 중" && seen.hasSuffix("질문 오래 하나 | 답 답: 오래 하나 | 질문 그다음 질문 | 답 답: 그다음 질문"), (waiting, seen.suffix(80)))
        let halted = await page("document.querySelector('[data-stopped]')?.textContent.slice(0, 8) ?? '없음'"); check("페이지의 답도 멈춘다", halted.contains("오래"), halted)
        await wait(1.3); d.ask("오래 둘"); await wait(0.62); d.stop(); await wait(1.8); let still = await streaming("오래 둘"); check("막 보낸 질문도 멈춘다", !still, seen)

    }

    /// 새 대화와, 보낼 수 없는 질문
    private static func daumNew(_ window: NSWindow) async {
        let d = await open(window)
        d.newChat(); d.ask("보내지 말 것"); await wait(0.05); d.stop(); await wait(2); seen = await talk()
        check("새 대화를 여는 중에 중지하면 보내지 않는다", seen.isEmpty && d.note.isEmpty, (seen, d.note))
        d.newChat(); d.ask("https://example.com 요약\n  들여 쓴 줄"); check("새 대화의 첫 질문도 줄바꿈과 링크를 그대로 보낸다", await settle("질문 https://example.com 요약\n  들여 쓴 줄 | 답 답: https://example.com 요약\n  들여 쓴 줄"), seen)
        d.ask(String(repeating: "가", count: 5001)); await until(6) { d.note == "5,000자 넘음" }; check("너무 긴 질문은 알려 준다", d.note == "5,000자 넘음", d.note)
        _ = await page("document.querySelector('form').remove(); ''"); d.ask("입력창이 없을 때"); check("입력창이 없는 화면이면 새로 연다", await settle("질문 입력창이 없을 때 | 답 답: 입력창이 없을 때", 14), seen)
        d.newChat(); await wait(0.1); d.newChat(); d.ask("새 대화"); check("새 대화를 연 다음 묻는다", await settle("질문 새 대화 | 답 답: 새 대화"), seen)
    }

    private static func daumLogin(_ window: NSWindow) async {
        let d = await open(window)
        _ = await page("document.querySelector('form').insertAdjacentHTML('beforeend', '<div class=aio-chat-login-card>로그인</div>'); ''"); d.ask("넷째"); await until(4) { d.note == "로그인 필요" }
        check("로그인하라는 카드가 뜨면 보여 준다", await page("getComputedStyle(document.querySelector('form')).display") != "none" && d.note == "로그인 필요", d.note)
        _ = await page("document.querySelector('.aio-chat-login-card').remove(); ''"); for _ in 0..<40 { seen = await talk(); if seen.hasSuffix("질문 넷째 | 답 답: 넷째") { break }; await wait(0.1) }
        check("로그인하면 기다리던 질문을 보낸다", seen.hasSuffix("질문 넷째 | 답 답: 넷째") && d.note.isEmpty, (seen, d.note))
        d.newChat(); d.ask("로그인할 질문"); d.ask("그다음"); await until(6) { d.note == "로그인 필요" }; let card = d.note
        _ = await page("sessionStorage.in = 1; location.reload(); ''"); check("로그인 카드를 부른 질문도 로그인한 뒤에 다시 보낸다", await settle("질문 로그인할 질문 | 답 답: 로그인할 질문 | 질문 그다음 | 답 답: 그다음") && card == "로그인 필요", (card, seen, d.note))
        await until(5) { !d.working }; check("답이 끝나면 쉬는 상태가 된다", !d.working && d.note.isEmpty, (d.working, d.note))
        _ = await page("delete sessionStorage.in; ''"); d.newChat(); d.ask("로그인할 둘째 질문"); await until(6) { d.note == "로그인 필요" }; let idle = d.working && !d.busy
        d.stop(); await until(4) { !d.working }; check("로그인을 기다리는 질문도 그만둘 수 있다", idle && !d.working && d.note.isEmpty, (idle, d.working, d.note))

    }

    /// 확인 창과 끊긴 인터넷
    private static func daumBlocked(_ window: NSWindow) async {
        let d = await open(window)
        d.newChat(); d.ask("확인창 하나"); await until(6) { d.note == "확인 필요" }; let asks = d.note == "확인 필요" && !d.busy
        _ = await page("sessionStorage.ok = 1; location.reload(); ''"); check("Daum이 확인을 요구하면 알려 주고, 확인하면 질문을 보낸다", await settle("질문 확인창 하나 | 답 답: 확인창 하나") && asks, (asks, seen, d.note))
        await until(5) { !d.working }; _ = await page("delete sessionStorage.ok; ''"); d.ask("확인창 둘"); await until(6) { d.note == "확인 필요" }
        _ = await page("document.querySelector('.aio-chat-alert').remove(); ''"); await until(6) { d.note == "못 보냄" }; await wait(1.2); seen = await talk()
        check("확인 창을 그냥 닫으면 다시 보내지 않고 알려 준다", d.note == "못 보냄" && !d.working && seen.hasSuffix("답 답: 확인창 하나 | 질문 확인창 둘"), (d.note, d.working, seen))
        check("그때는 Daum의 입력창을 보인다", await page("getComputedStyle(document.querySelector('form')).display") != "none")
        d.newChat(); d.ask("사람인지 묻는 질문"); await until(6) { d.note == "확인 필요" }; await wait(5); let there = await page("location.pathname")
        _ = await page("sessionStorage.ok = 1; location.href = '/moai?w=ai'; ''"); check("사람인지 묻는 화면은 건드리지 않고 기다렸다가 보낸다", await settle("질문 사람인지 묻는 질문 | 답 답: 사람인지 묻는 질문") && there == "/captcha", (there, seen, d.note))

        d.newChat(); let q = "다시 열릴  질문\n둘째 줄"; d.ask(q); await until(6) { d.working && d.note.isEmpty }
        for _ in 0..<40 { if await page("String(!!document.querySelector('.is-streaming'))") == "true" { break }; await wait(0.1) }
        _ = await page("location.reload(); ''"); _ = await settle("질문 \(q) | 답 답: \(q)"); await until(8) { !d.working }; await wait(0.7); seen = await talk()
        check("답하는 중에 화면이 다시 열려도 같은 질문을 두 번 보내지 않는다", seen == "질문 \(q) | 답 답: \(q)" && !d.working && d.note.isEmpty, (seen, d.working, d.note))
        _ = await page("location.href = '/elsewhere'; ''"); await wait(0.6); let away = await page("location.pathname"); d.ask("돌아와서 물음")
        check("칸이 다른 화면에 가 있으면 돌아와서 묻는다", await settle("질문 돌아와서 물음 | 답 답: 돌아와서 물음") && away == "/elsewhere", (away, seen, d.note))

        kill(pid_t(ProcessInfo.processInfo.environment["FAKE_DAUM_PID"] ?? "")!, SIGKILL); await wait(0.3)
        d.newChat(); d.ask("끊긴 뒤"); await until(8) { d.offline && !d.note.isEmpty }
        check("인터넷이 끊기면 알려 준다", d.offline && d.note == "연결 안 됨", (d.offline, d.note))
        let again = Process(); again.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["STRESS_HERMES"]!).deletingLastPathComponent().appendingPathComponent("daum")
        again.environment = ProcessInfo.processInfo.environment.merging(["FAKE_PORT": "\(Daum.home.port!)"]) { $1 }; try! again.run(); await wait(0.6)
        d.ask("다시 이어진 뒤"); check("다시 연결되면 새로 열어 묻는다", await settle("질문 다시 이어진 뒤 | 답 답: 다시 이어진 뒤") && !d.offline && d.note.isEmpty, (seen, d.offline, d.note)); again.terminate()
    }

    // MARK: 설치 안내

    private static func install(_ window: NSWindow) async {
        // 진짜 폴더로 만들어 본다. locked는 공식 Node.js 설치 파일처럼 npm의 폴더에 쓸 수 없는 Mac이다
        func npm(_ name: String, folder: Bool = true, locked: Bool = false) -> String? {
            let at = dir.appendingPathComponent("node-" + name), m = FileManager.default; try? m.createDirectory(at: at.appendingPathComponent("bin"), withIntermediateDirectories: true)
            m.createFile(atPath: at.path + "/bin/npm", contents: nil, attributes: [.posixPermissions: 0o755])
            if folder { try? m.createDirectory(at: at.appendingPathComponent("lib/node_modules"), withIntermediateDirectories: true); chmod(at.path + "/lib/node_modules", locked ? 0o555 : 0o755) }
            return Freebuff.installer(in: ["PATH": "/bin:" + at.path + "/bin"])
        }
        let ways = (Freebuff.installer(in: ["PATH": "/bin"]), npm("mine"), npm("elsewhere", folder: false), npm("locked", locked: true))
        check("Mac에 맞는 설치 명령을 고른다", ways == (nil, "npm install -g freebuff", "npm install -g freebuff", "npm install -g --prefix ~/.local freebuff"), ways)

        // 단추. 앱은 페이지를 열고 명령을 복사할 뿐 실행하지 않는다
        func press(_ s: Service, _ command: String? = nil) async -> (opened: [String], copied: [String], terminals: Int, checks: Int) {
            var checks = 0, copied: [String] = []; Browser.opened = []; Handoff.terminals = 0
            let w = stage(NSHostingView(rootView: InstallGuide(service: s, command: command) { checks += 1 }.frame(width: 300, height: 620).background(Color.white)), 300, 620); await wait(0.4)
            for p in buttons(w) { Handoff.copied = ""; click(w, p); await wait(0.25); if !Handoff.copied.isEmpty { copied.append(Handoff.copied) } }
            w.orderOut(nil); return (Browser.opened, copied, Handoff.terminals, checks)
        }
        let solar = await press(.solar), hermes = await press(.hermes), node = await press(.freebuff), buff = await press(.freebuff, "npm install -g freebuff")
        check("SolarWorks: 공식 페이지", solar == (["https://release.solarwork.dev/#download"], [], 0, 1), solar)
        check("Hermes: 공식 페이지와 터미널 명령", hermes == (["https://hermesagent.com/desktop"], ["curl -fsSL https://hermesagent.com/install.sh | bash"], 0, 1), hermes)
        check("Freebuff: npm이 없으면 Node.js부터", node == (["https://nodejs.org/ko/download", "https://freebuff.com/docs/install"], [], 0, 1), node)
        check("Freebuff: 명령을 복사하고 터미널을 연다", buff == (["https://freebuff.com/docs/install"], ["npm install -g freebuff", "npm install -g freebuff"], 1, 1), buff)

        // 셋 다 없는 Mac
        let names = ["STRESS_SOLAR", "STRESS_HERMES", "STRESS_FREEBUFF"], real = names.map { ProcessInfo.processInfo.environment[$0]! }; flag("login", true)
        for (n, v) in zip(names, ["none", "none", "/없는/프로그램"]) { setenv(n, v, 1) }
        let m = AskModel(); window.setContentSize(NSSize(width: 1332, height: 712)); window.contentView = NSHostingView(rootView: ContentView(model: m, updater: Updater { false }))
        func missing() -> [Bool] { [m.solar.missing, m.hermes.missing, m.freebuff.state == .missing] }
        func back() { NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil) }
        check("없는 프로그램을 켤 때 알아본다", await until(12) { missing() == [true, true, true] }, missing()); await wait(0.5)
        m.ask("하나"); await until(8) { m.daum.asked && !m.daum.working }
        check("없는 칸은 두고 Daum에는 묻는다", m.daum.asked && m.solar.question.isEmpty && m.hermes.question.isEmpty && !m.freebuff.asked && !m.running, (m.daum.asked, m.solar.question, m.hermes.question, m.freebuff.asked, m.busy))
        _ = await LoginShell.environment()          // 창이 스스로 앞에 나와 읽는 중이었으면 끝나기를 기다린다
        var states: [Freebuff.State] = []; let watch = m.freebuff.$state.sink { states.append($0) }, reads = LoginShell.reads
        back(); back(); await until(12) { LoginShell.reads > reads }; _ = await LoginShell.environment(); await wait(0.5); let more = LoginShell.reads - reads
        check("돌아왔는데 아직 없으면 화면은 그대로이고, 셸에는 한꺼번에 묻는다", missing() == [true, true, true] && states == [.missing] && (1...2).contains(more), (missing(), states, more))
        for (n, v) in zip(names, real) { setenv(n, v, 1) }; back()
        check("설치하고 돌아오면 저절로 찾아 켠다", await until(20) { missing() == [false, false, false] && m.freebuff.state == .ready }, (missing(), m.freebuff.state)); watch.cancel(); await wait(0.5)
        m.ask("둘"); await until(15) { m.solar.phase == .done && m.hermes.phase == .done && m.freebuff.turns.last?.elapsed != nil }
        check("그다음부터는 네 곳 모두 답한다", [m.solar.answer, m.hermes.answer, m.freebuff.turns.last?.answer] == ["답: 둘", "답: 둘", "답: 둘"], (m.solar.answer, m.solar.status, m.hermes.answer, m.hermes.status, shows(m.freebuff))); await m.close()
    }

    // MARK: 창

    private static func app(_ window: NSWindow) async {
        flag("login", true)
        let m = AskModel(); window.setContentSize(NSSize(width: 1332, height: 712)); window.contentView = NSHostingView(rootView: ContentView(model: m, updater: Updater { false }))
        _ = await until(12) { m.freebuff.state == .ready }; await wait(0.5)
        func field() -> NSView? { Stress.find(window.contentView!) }
        func type(_ s: String) { if !(window.firstResponder is NSTextView), let f = field() { window.makeFirstResponder(f) }; (window.firstResponder as? NSTextView)?.insertText(s, replacementRange: NSRange(location: NSNotFound, length: 0)) }
        type("첫 줄"); await wait(0.2); Stress.pressReturn(.shift); await wait(0.2); type("둘째 줄"); await wait(0.3)
        check("Shift+Enter는 줄을 바꾼다", m.draft == "첫 줄\n둘째 줄", m.draft.debugDescription)
        m.draft = ""; await wait(0.2); type("   "); await wait(0.1); Stress.pressReturn([]); await wait(0.2)
        check("빈 질문은 보내지 않는다", m.solar.question.isEmpty && !m.daum.asked, m.solar.question); m.draft = ""; await wait(0.2)
        type("가\u{2028}나\r\n다"); await wait(0.2); m.draft = m.draft; let raw = m.draft; m.draft = ""; await wait(0.2)
        check("입력창은 특수한 줄바꿈도 받는다", !raw.isEmpty, raw.debugDescription)
        type("모두에게"); await wait(0.2); Stress.pressReturn([]); await wait(0.3)
        check("Enter로 보낸다", m.solar.question == "모두에게" && m.draft.isEmpty, (m.solar.question, m.draft))
        await until(15) { m.solar.phase == .done && m.hermes.phase == .done && m.freebuff.turns.last?.answer == "답: 모두에게" }
        let page = (try? await m.daum.web.evaluateJavaScript("[...document.querySelectorAll('.aio-chat-msg--user')].map(e => '질문 ' + e.textContent).join()")) as? String ?? ""
        check("네 곳이 모두 받는다", m.solar.answer == "답: 모두에게" && m.hermes.answer == "답: 모두에게" && m.freebuff.turns.map(\.answer) == ["답: 모두에게"] && page.contains("질문 모두에게"),
              (m.solar.answer, m.hermes.answer, m.freebuff.turns, page))
        type("이어서"); await wait(0.2); Stress.pressReturn([]); await until(15) { m.solar.answer == "답: 이어서" && m.hermes.answer == "답: 이어서" }
        check("이어서 묻는다", m.solar.history.count == 1 && m.hermes.history.count == 1, (m.solar.history.count, m.hermes.history.count))
        await until(15) { m.freebuff.turns.last?.answer == "답: 이어서" && !m.daum.working }

        // 칸마다 있는 입력창
        for s in Service.allCases {
            window.makeFirstResponder(Stress.find(window.contentView!, "\(s.name)에만")); await wait(0.1); type("\(s.name)만")
            if s == .solar { await wait(0.2); check("칸의 입력창은 글을 따로 둔다", m.drafts.map(\.text) == ["SolarWorks만", "", "", ""] && m.draft.isEmpty, (m.drafts.map(\.text), m.draft)) }
            await wait(0.2); Stress.pressReturn([]); await wait(0.2)
        }
        await until(15) { m.solar.phase == .done && m.hermes.phase == .done && m.freebuff.turns.last?.answer == "답: Freebuff만" && !m.daum.working }
        let asked = (try? await m.daum.web.evaluateJavaScript("[...document.querySelectorAll('.aio-chat-msg--user')].map(e => e.textContent).join()")) as? String ?? "", solar = m.solar.history.map(\.question) + [m.solar.question], hermes = m.hermes.history.map(\.question) + [m.hermes.question]
        check("칸의 입력창은 그 칸에만 보낸다", solar == ["모두에게", "이어서", "SolarWorks만"] && hermes == ["모두에게", "이어서", "Hermes만"] && asked == "모두에게,이어서,Daum AI만" && m.freebuff.turns.map(\.question) == ["모두에게", "이어서", "Freebuff만"] && m.drafts.allSatisfy(\.text.isEmpty),
              (solar, hermes, asked, m.freebuff.turns.map(\.question), m.drafts.map(\.text)))

        // 새 대화 단추: 칸마다 오른쪽 위에 하나, 맨 아래 입력창 왼쪽에 모두를 비우는 것 하나
        func empty() -> [Bool] { [m.solar.question.isEmpty && m.solar.history.isEmpty, m.hermes.question.isEmpty && m.hermes.history.isEmpty, !m.daum.asked, !m.freebuff.asked && m.freebuff.turns.isEmpty] }
        let panes = Board(size: CGSize(width: 1332, height: 603), split: m.split).frames
        m.drafts[2].text = "적던 글"
        for i in [1, 2] { click(window, CGPoint(x: panes[i].maxX - 21, y: 42 + panes[i].minY + 20)); await until(2) { empty()[i] } }
        check("칸의 새 대화 단추는 그 칸만 비운다", empty() == [false, true, true, false], empty()); await wait(0.3); type("에 이어서"); await wait(0.2)
        check("비운 칸의 입력창으로 가고, 적던 글은 끝에 이어 쓴다", m.drafts.map(\.text) == ["", "", "적던 글에 이어서", ""], m.drafts.map(\.text)); m.drafts[2].text = ""
        click(window, CGPoint(x: 222, y: 670)); await until(2) { !empty().contains(false) }; check("입력창 옆의 새 대화 단추는 모두 비운다", !empty().contains(false) && !m.talking, empty()); await wait(0.5)

        m.solar.ask("멈춤"); m.hermes.ask("멈춤"); await wait(0.8); m.stop(); check("모두 멈춘다", m.solar.phase == .idle && m.hermes.phase == .idle, (m.solar.phase, m.solar.status, m.hermes.phase, m.hermes.status))
        m.newChat(); await wait(0.5); check("모두 새 대화", m.solar.question.isEmpty && !m.daum.asked && m.solar.history.isEmpty && m.hermes.history.isEmpty && window.firstResponder is NSTextView)
        let pids = ["solar", "server", "hermes", "freebuff"].flatMap { log($0).compactMap { $0["start"] as? Int } }.map { pid_t($0) }, t = Date()
        await m.close(); await wait(0.3); let s = Date().timeIntervalSince(t)
        check("앱을 닫으면 켠 프로그램이 모두 끝난다", pids.count >= 4 && pids.allSatisfy(gone) && s < 3.5, (pids.filter { !gone($0) }, s)); print("      \(String(format: "%.1f", s))초")
    }

    /// 창을 닫고, 다시 열고, 끄는 일이 겹칠 때. freebuff는 언제나 세션을 반납하고 꺼지고, 묻던 것은 사라지지 않는다. 진짜처럼 반납하는 데 시간이 걸리게 한다.
    private static func rest() async {
        flag("login", true); flag("fb-slow", true)
        let m = AskModel(), f = m.freebuff; f.view.setFrameSize(NSSize(width: 340, height: 640)); m.wake()
        func polite(_ n: Int) -> Bool { has("start") - leftover().count == n && has("bye") == n && has("killed") == 0 }          // 끝난 것이 n개이고 모두 스스로 끝났다
        func told() -> Any { (f.state, log("freebuff").suffix(5)) }
        f.ask("기억 하얀곰"); await Checks.rest(f, 1); check("먼저 묻고 답을 받는다", f.turns.last?.answer == "답: 기억 하얀곰", told())

        m.rest(); await wait(0.5); m.wake()
        check("닫자마자 다시 열어도 반납하고 꺼졌다가 다시 켜진다", await until(12) { has("start") == 2 && f.state == .ready } && polite(1), told())
        f.ask("기억?"); await Checks.rest(f, 2); check("대화도 이어진다", f.turns.last?.answer == "하얀곰", told())

        m.rest(); await wait(0.5); m.newChat(); f.ask("둥둥이에게 물음"); await wait(0.05); m.wake(); await Checks.rest(f, 1)
        check("쉬러 가는 사이 새로 물어도 새 대화로 답한다", shows(f) == ["둥둥이에게 물음 → 답: 둥둥이에게 물음"] && polite(2), (shows(f), told()))

        _ = try? await f.view.evaluateJavaScript("post('in', '/model'); 1"); await wait(0.3); _ = try? await f.view.evaluateJavaScript("post('in', '\\r'); 1"); await until(4) { f.state == .other }
        f.newChat(); f.ask("막힌 화면 뒤의 질문"); await until(20) { f.turns.last?.elapsed != nil }
        check("새 대화를 열다 막히면 다시 켜고, 그사이 한 질문도 보낸다", shows(f) == ["막힌 화면 뒤의 질문 → 답: 막힌 화면 뒤의 질문"] && polite(3), (shows(f), told()))

        m.hermes.ask("안녕"); await until(8) { m.hermes.phase == .done }; let pid = m.hermes.helper?.pid ?? 0; flag("deaf", true)
        m.rest(); await wait(0.2); let t = Date(); await m.close(); let s = Date().timeIntervalSince(t)
        check("쉬러 가는 사이 끝내도 반납할 때까지 기다린다", polite(4) && leftover().isEmpty && s < 4, (s, told())); check("스스로 끝나지 않는 프로그램도 남기지 않는다", pid > 0 && gone(pid), pid)
    }

    // MARK: 둥둥이

    private static func buddy() async {
        flag("login", true)
        let screen = NSRect(x: -9000, y: -9000, width: 1200, height: 800); Buddy.screens = { [screen] }
        let m = AskModel(), w = stage(NSHostingView(rootView: ContentView(model: m, updater: Updater { false })), 1332, 712); var opened = 0, b = Buddy(m) { opened += 1 }; b.start()
        await until(12) { m.freebuff.state == .ready }
        func field() -> NSTextView? { if !(b.pill.firstResponder is NSTextView), let f = Stress.find(b.pill.contentView!) { b.pill.makeFirstResponder(f) }; return b.pill.firstResponder as? NSTextView }
        func type(_ s: String) { field()?.insertText(s, replacementRange: NSRange(location: NSNotFound, length: 0)) }
        check("처음에는 오른쪽 아래에 나와 있다", b.body.isVisible && !b.pill.isVisible && screen.contains(b.body.frame) && b.body.frame.midX > screen.midX && b.body.frame.midY < screen.midY, b.body.frame)

        // 입력창
        b.face.entered(); await wait(0.03); b.face.left(); await wait(0.3); check("지나가기만 하면 입력창이 나오지 않는다", !b.pill.isVisible)
        b.face.entered(); check("올리고 있으면 나온다", await until(1) { b.pill.isVisible } && b.face.happy, b.pill.isVisible)
        b.face.left(); check("떠나면 들어간다", await until(1) { !b.pill.isVisible } && !b.face.happy)
        var typing = true; Buddy.typing = { typing }; b.face.entered(); await wait(0.4); let early = b.pill.isVisible; typing = false
        check("다른 곳에 글을 치는 동안에는 기다렸다가 나온다", await until(1) { b.pill.isVisible } && !early, early); b.face.left(); await until(1) { !b.pill.isVisible }
        check("글을 치다 잠깐 멈춰도 마우스를 움직이기 전에는 나오지 않는다", Buddy.typing(key: 0.3, mouse: 0.1) && Buddy.typing(key: 5, mouse: 60) && !Buddy.typing(key: 1, mouse: 0.1) && !Buddy.typing(key: 600, mouse: 0.02))
        b.unfold(); type("적던 글"); await wait(0.1); b.face.left(); await wait(0.4); check("적던 글이 있으면 떠나도 그대로 있다", b.pill.isVisible && b.draft.text == "적던 글", (b.pill.isVisible, b.draft.text))
        b.fold(); await wait(0.1); b.unfold(); await wait(0.1); type("에 이어서"); await wait(0.1); check("다시 나와도 적던 글이 남아 있고 끝에 이어 쓴다", b.draft.text == "적던 글에 이어서", b.draft.text)
        _ = field(); Stress.press("\u{1b}", 53, in: b.pill); check("Esc를 누르면 지우고 들어간다", await until(1) { !b.pill.isVisible } && b.draft.text.isEmpty, (b.pill.isVisible, b.draft.text))
        b.unfold(); await wait(0.1); let one = b.pill.frame.height; type("첫 줄"); _ = field(); Stress.pressReturn(.option, in: b.pill); await wait(0.2); type("둘째 줄"); await wait(0.3)
        check("여러 줄을 적으면 위로 늘어난다", b.pill.frame.height > one + 15 && b.draft.text == "첫 줄\n둘째 줄", (one, b.pill.frame.height, b.draft.text)); b.fold(clear: true)

        // 묻기. 이 시험에서는 창이 닫혀 있다
        for q in ["기억 하얀곰", "새 질문"] {
            b.seen(); b.unfold(); await wait(0.1); type(q); await wait(0.1); _ = field(); Stress.pressReturn(in: b.pill); await until(1) { !b.pill.isVisible }
            await until(20) { !m.running && m.solar.phase == .done && m.hermes.phase == .done && m.freebuff.turns.last?.question == q && m.freebuff.turns.last?.answer.isEmpty == false }
        }
        check("Enter를 누르면 창을 열고 모두에 묻는다", opened == 2 && m.solar.answer == "답: 새 질문" && m.hermes.answer == "답: 새 질문" && b.draft.text.isEmpty, (opened, m.solar.answer, m.hermes.answer))
        check("새 대화로 묻는다", m.solar.history.isEmpty && m.hermes.history.isEmpty && m.freebuff.turns.count == 1, (m.solar.history.count, m.freebuff.turns.map(\.question)))
        check("보지 않는 사이 답이 끝나면 알린다", await until(1) { b.face.mark == .done }, b.face.mark)
        m.wake(); m.ask("오래"); await until(8) { m.solar.phase == .running && m.hermes.phase == .running }; b.unfold(); await wait(0.1); type("창을 보다가"); await wait(0.1); _ = field(); Stress.pressReturn(in: b.pill)
        await until(25) { !m.running && m.solar.phase == .done && m.hermes.phase == .done && m.freebuff.turns.last?.question == "창을 보다가" && m.freebuff.turns.last?.answer.isEmpty == false }
        let page = (try? await m.daum.web.evaluateJavaScript("[...document.querySelectorAll('.aio-chat-msg--user')].map(e => e.textContent).join()")) as? String ?? ""
        check("창이 열려 있고 답하는 중이어도 새 대화로 묻는다", m.solar.answer == "답: 창을 보다가" && m.hermes.answer == "답: 창을 보다가" && m.solar.history.isEmpty && m.hermes.history.isEmpty && shows(m.freebuff) == ["창을 보다가 → 답: 창을 보다가"] && page == "창을 보다가", (m.solar.answer, m.hermes.answer, m.solar.history.count, m.hermes.history.count, shows(m.freebuff), page))
        m.rest(); b.seen(); check("창을 닫으면 본 것으로 친다", b.face.mark == .none)
        m.hermes.ask("승인"); await until(8) { b.face.mark == .needed }; check("승인을 기다리면 알린다", b.face.mark == .needed && b.face.busy == [false, true, false, false], (b.face.mark, b.face.busy, m.hermes.permissions.count))
        m.hermes.permissions.forEach { m.hermes.reply($0, option: nil) }; await until(8) { !m.running && !m.waiting }

        // 창을 닫아 두면 켠 프로그램을 끄고, 다시 물으면 이어진다
        m.solar.ask("기억 파란기린"); m.freebuff.ask("기억 파란기린"); m.rest(); await until(3) { m.running }; let awake = m.awake != nil
        check("쉴 때도 받던 답은 마저 받는다", await until(12) { m.solar.answer == "답: 기억 파란기린" && m.freebuff.turns.last?.answer == "답: 기억 파란기린" }, (m.solar.answer, m.freebuff.turns.last as Any))
        check("그동안에는 시스템이 앱을 느리게 하지 않게 해 둔다", await until(3) { m.awake == nil } && awake, (awake, m.busy))
        func alive() -> [Int] { ["solar", "server", "hermes", "freebuff"].flatMap { log($0).compactMap { $0["start"] as? Int } }.filter { !gone(pid_t($0)) } }
        check("다 받으면 켠 프로그램을 끈다", await until(8) { alive().isEmpty }, alive())
        m.wake(); check("창을 열면 freebuff를 다시 켠다", await until(12) { m.freebuff.state == .ready }, m.freebuff.state)
        m.solar.ask("기억?"); m.freebuff.ask("기억?"); await until(15) { m.solar.phase == .done && m.freebuff.turns.last?.question == "기억?" && !m.freebuff.busy }
        check("쉬었다가 물어도 이어진다", m.solar.answer == "파란기린" && m.freebuff.turns.last?.answer == "파란기린", (m.solar.answer, m.freebuff.turns.last as Any))
        let resting = Task { await m.freebuff.rest() }; await wait(0.05); m.freebuff.ask("끄는 중에"); _ = await resting.value
        check("끄는 중에 물어도 다시 켜서 답한다", await until(20) { m.freebuff.turns.last?.answer == "답: 끄는 중에" }, (m.freebuff.state, m.freebuff.turns.last as Any))

        // 자리
        for (what, at, left) in [("오른쪽 끝", NSPoint(x: screen.maxX - 66, y: screen.minY), true), ("왼쪽 끝", NSPoint(x: screen.minX, y: screen.midY), false), ("왼쪽 위", NSPoint(x: screen.minX, y: screen.maxY - 66), false), ("오른쪽 위", NSPoint(x: screen.maxX - 66, y: screen.maxY - 66), true)] {
            let r = NSRect(origin: at, size: b.body.frame.size), p = Buddy.spot(r, 170, in: screen).insetBy(dx: Buddy.margin, dy: Buddy.margin)
            check("입력창이 화면 안에 놓인다: \(what)", screen.contains(p) && !p.intersects(r.insetBy(dx: 6, dy: 0)) && (p.midX < r.midX) == left, (r, p))
        }
        b.body.setFrameOrigin(NSPoint(x: screen.minX + 300, y: screen.minY + 300)); b.face.moved(); b.body.orderOut(nil); b = Buddy(m) {}; b.start()
        check("옮긴 자리를 기억한다", b.body.frame.origin == NSPoint(x: screen.minX + 300, y: screen.minY + 300), b.body.frame)
        b.body.setFrameOrigin(NSPoint(x: 5000, y: 5000)); b.face.moved(); b.body.orderOut(nil); b = Buddy(m) {}; b.start(); check("그 자리가 화면 밖이면 처음 자리로 온다", screen.contains(b.body.frame), b.body.frame)

        // 메뉴
        let plain = b.menu().items.count; var shown = 0; b.news = { ("1.2.3", { shown += 1 }) }; let fresh = b.menu(); fresh.performActionForItem(at: 0); await wait(0.1)
        check("받아 둔 새 버전이 있으면 둥둥이 메뉴의 맨 위에 나오고, 고르면 업데이트 화면을 연다", fresh.items.count == plain + 2 && fresh.items[0].title == "새 버전 1.2.3 업데이트…" && shown == 1, (fresh.items.map(\.title), shown))

        // 숨기
        b.hide(until: Date().addingTimeInterval(3600)); check("스누즈하면 숨지만 앱은 남는다", !b.body.isVisible && b.stays); b = Buddy(m) {}; b.start(); check("앱을 다시 켜도 스누즈가 이어진다", !b.body.isVisible && b.away != nil && b.stays)
        b.hide(until: Date().addingTimeInterval(0.3)); check("때가 되면 돌아온다", await until(2) { b.body.isVisible } && b.away == nil)
        b.hide(until: .distantFuture); check("숨기면 다시 부를 때까지 나오지 않는다", !b.body.isVisible && !b.stays); b = Buddy(m) {}; b.start(); check("앱을 다시 켜도 숨어 있다", !b.body.isVisible && !b.stays); b.unfold(); check("숨어 있으면 입력창도 나오지 않는다", !b.pill.isVisible)
        b.hide(until: nil); check("부르면 나온다", b.body.isVisible && b.stays); await m.close(); w.orderOut(nil)
    }

    /// 앱을 끄는 순서. 다 닫은 뒤에 또 끄라고 해도 바로 끝나야 한다
    private static func quitting() async {
        let d = AppDelegate(), app = NSApplication.shared; var quits = 0; Quit.now = { quits += 1 }
        d.model.wake(); d.closed(); check("둥둥이가 있으면 창을 닫아도 앱이 남아 쉰다", quits == 0 && !d.model.shown, (quits, d.model.shown))
        d.buddy.hide(until: .distantFuture); check("둥둥이를 숨기는 것만으로는 앱이 끝나지 않는다", quits == 0 && !d.applicationShouldTerminateAfterLastWindowClosed(app), quits)
        d.model.wake(); d.closed(); check("둥둥이를 숨겼으면 창을 닫을 때 앱도 끝난다", quits == 1, quits)
        d.model.solar.ask("오래"); await until(8) { log("solar").last?["start"] != nil && d.model.solar.helper != nil }; let pid = d.model.solar.helper!.pid
        check("켠 프로그램을 닫을 때까지 기다린다", d.applicationShouldTerminate(app) == .terminateLater && d.applicationShouldTerminate(app) == .terminateLater)
        d.closed(); check("끄는 중에 숨긴 창 때문에 다시 끄려 하지 않는다", quits == 1, quits)
        check("다 닫은 뒤에는 바로 끝낸다", await until(6) { d.applicationShouldTerminate(app) == .terminateNow } && gone(pid), gone(pid))
    }

    // MARK: 업데이트

    /// 앱이 스스로 새 버전으로 바꾼다. 폴더마다 다른 설치 파일이 있고(Tests/update.sh), 제대로 된 것은 good뿐이다.
    private static func update() async {
        let env = ProcessInfo.processInfo.environment, app = Bundle.main.bundleURL, feed = URL(string: env["UPDATE_FEED"]!)!
        func made(_ name: String) -> Updater { Updater(app: app, feed: feed.appendingPathComponent(name + ".json")) { false } }
        let temp = try! FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true).deletingLastPathComponent()          // 받은 것을 푸는 곳
        func rooms() -> Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: temp.path)) ?? []) }; let before = rooms()
        func pages() -> Int {          // 없는 파일을 받으면 놓이는 시험 서버의 안내 글. 이 폴더는 다른 앱도 쓰므로 내용을 보고 센다
            let t = NSTemporaryDirectory(); return ((try? FileManager.default.contentsOfDirectory(atPath: t)) ?? []).filter { $0.hasPrefix("CFNetworkDownload") && (try? String(contentsOfFile: t + $0, encoding: .utf8))?.contains("Error code: 404") == true }.count
        }; let left = pages()
        for (name, what, why) in [("broken", "서명한 뒤에 고친 앱", "서명이"), ("adhoc", "서명한 사람을 알 수 없는 앱", "서명이"), ("bare", "서명하지 않은 설치 파일", "서명이"), ("other", "같은 개발자의 다른 앱", "서명이"),
                                  ("older", "이름만 새 버전인 예전 앱", "새롭지 않습니다"), ("future", "이 macOS에서 쓸 수 없는 앱", "macOS 99.0부터"), ("missing", "없는 설치 파일", "내려받지 못했습니다"), ("nowhere", "없는 안내", "확인하지 못했습니다")] {
            let u = made(name); await u.check(); check("받지 않는다: \(what)", u.state == .none && u.staged == nil && u.problem.contains(why), (u.state, u.problem))
        }
        check("받다 실패한 파일을 남기지 않는다", pages() == left, (left, pages()))
        unsetenv("STRESS_UNNOTARIZED"); let n = made("good"); await n.check(); check("받지 않는다: 공증받지 않은 앱", n.state == .none && n.problem.contains("Apple이 확인하지"), (n.state, n.problem)); setenv("STRESS_UNNOTARIZED", "1", 1)
        let same = made("same"); await same.check(); check("같은 버전이면 받지 않는다", same.state == .none && same.problem.isEmpty, (same.state, same.problem))

        let spoiled = made("good"); await spoiled.check(); try? "x".write(to: spoiled.staged!.appendingPathComponent("Contents/Info.plist"), atomically: true, encoding: .utf8)
        await spoiled.finish(); check("받아 둔 사이에 고쳐졌으면 바꾸지 않는다", Updater.version(of: app) == "0.9.1", Updater.version(of: app))
        let off = made("good"); await off.check(); let kept = off.staged!; off.automatic = false; await off.finish()
        check("자동 업데이트를 끄면 받아 둔 것도 버린다", off.state == .none && Updater.version(of: app) == "0.9.1" && !FileManager.default.fileExists(atPath: kept.path), off.state)

        off.automatic = true; let late1 = Task { await off.check() }; await until(8) { off.opening }; off.automatic = false; await late1.value
        check("받는 사이에 자동 업데이트를 꺼도 버린다", off.state == .none && off.staged == nil && off.problem.isEmpty && rooms() == before, (off.state, off.problem, rooms().subtracting(before))); off.automatic = true

        let bad = made("older"); await bad.check(); await bad.check(); let quiet = bad.problem.isEmpty; await bad.check(byHand: true)
        check("쓸 수 없던 버전은 저절로 다시 받지 않고, 사용자가 확인하면 다시 본다", quiet && bad.problem.contains("새롭지 않습니다"), (quiet, bad.problem))
        let quick = made("older"), opened = Task { await quick.check() }; await until(8) { quick.opening }; let was = quick.opening; await quick.finish()
        check("설치 파일을 여는 중에 끄면 닫을 때까지 기다린다", was && !quick.opening && Updater.version(of: app) == "0.9.1", (was, quick.opening)); await opened.value
        let lost = made("good"); await lost.check(); let first = lost.staged!; await lost.check(); let held = lost.staged == first; try? FileManager.default.removeItem(at: first); await lost.check()
        check("받아 둔 것이 사라졌으면 다시 받는다", held && lost.state == .ready("0.9.2") && lost.staged != first && lost.staged.map { Updater.version(of: $0) } == "0.9.2", (held, lost.state, lost.problem)); lost.automatic = false; lost.automatic = true

        // 화면. 창은 화면 밖에 둔다
        var quits = 0; Quit.now = { quits += 1 }; Settings.store.set(nil, forKey: "updated")
        func screen(_ u: Updater) -> NSWindow { stage(NSHostingView(rootView: ZStack(alignment: .topTrailing) { Color.white; UpdateCapsule(updater: u) }.overlay { UpdateCard(updater: u) }.frame(width: 860, height: 680)), 860, 680) }
        func press(_ w: NSWindow, _ i: Int) async { await wait(0.6); let b = buttons(w); if b.indices.contains(i) { click(w, b[i]) } else { check("단추가 있다", false, (i, b)) }; await wait(0.3) }
        let none = made("same"); await none.check(byHand: true); check("직접 확인했는데 새것이 없으면 그렇다고 알린다", none.card == .latest && none.state == .none, none.card as Any)
        let sour = made("older"); await sour.check(byHand: true); check("받지 못하면 왜 그런지 알린다", { if case .failed(let why) = sour.card { why.contains("새롭지 않습니다") } else { false } }(), sour.card as Any); sour.dismiss(); check("알림을 닫는다", sour.card == nil)
        let calm = made("good"); var seen: [Updater.State] = []; let eye = calm.$state.sink { seen.append($0) }; await calm.check(); eye.cancel()
        check("저절로 받을 때는 화면을 막지 않고 알림만 붙인다", calm.card == nil && seen == [.none, .loading("0.9.2"), .ready("0.9.2")], (calm.card as Any, seen))
        check("달라진 점과 크기를 함께 받는다", calm.news == Updater.News(version: "0.9.2", text: "- **시험** 배포", size: 1), calm.news)
        var w = screen(calm); await press(w, 0); check("알림을 누르면 달라진 점이 나온다", calm.card == .offer && quits == 0, calm.card as Any)
        let row = buttons(w); await wait(0.6); check("알림, 나중에, 지금 업데이트 단추가 있다", buttons(w).count == 3, row); await press(w, 1); check("나중에를 누르면 닫히고 알림은 남는다", calm.card == nil && calm.state == .ready("0.9.2") && quits == 0, (calm.card as Any, calm.state))
        calm.show(); await calm.check(byHand: true); check("받아 둔 뒤에 직접 확인하면 그것을 보인다", calm.card == .offer, calm.card as Any); calm.dismiss(); w.orderOut(nil)
        let hasty = made("good"), going = Task { await hasty.check(byHand: true) }; await until(8) { if case .loading = hasty.state { true } else { false } }; let early = hasty.card; hasty.install(); let mid = hasty.card; await going.value
        check("받는 중에 업데이트를 누르면 받는 대로 바꾸기 시작한다", early == .offer && mid == .working && hasty.installing && hasty.step == .close && quits == 1, (early as Any, mid as Any, hasty.installing, hasty.step, quits))
        hasty.dismiss(); hasty.install(); check("바꾸기 시작하면 닫히지도, 두 번 시작되지도 않는다", hasty.card == .working && quits == 1, (hasty.card as Any, quits))
        try? "x".write(to: hasty.staged!.appendingPathComponent("Contents/Info.plist"), atomically: true, encoding: .utf8); await hasty.finish(reopen: false)
        let sorry = made("good"); sorry.start(); check("바꾸지 못했으면 다시 열렸을 때 알린다", { if case .failed(let why) = sorry.card { why.contains("서명이") } else { false } }() && Updater.version(of: app) == "0.9.1" && Settings.store.object(forKey: "updated") == nil, sorry.card as Any)
        for asked in [true, false] {          // 바뀐 앱이 처음 켜졌을 때
            Settings.store.set(["version": "0.9.1", "text": "- 하나", "asked": asked] as [String: Any], forKey: "updated"); let after = made("same"); after.start()
            check(asked ? "시킨 업데이트가 끝나면 마쳤다고 보인다" : "끌 때 저절로 바뀐 것은 작게 알린다", after.card == (asked ? .done : nil) && after.arrived == Updater.News(version: "0.9.1", text: "- 하나"), (after.card as Any, after.arrived as Any))
            w = screen(after); await press(w, 0); check(asked ? "계속하기를 누르면 닫힌다" : "작은 알림을 누르면 달라진 점이 나온다", asked ? after.card == nil && after.arrived == nil : after.card == .done, (after.card as Any, after.arrived as Any)); w.orderOut(nil)
            let again = made("same"); again.start(); check("한 번만 알린다", again.card == nil && again.arrived == nil)
        }

        let u = made("good"); await u.check(); check("새 버전을 받아 둔다", u.state == .ready("0.9.2"), (u.state, u.problem)); guard let new = u.staged else { return }
        check("아직 바꾸지는 않는다", Updater.version(of: app) == "0.9.1"); await u.finish()
        check("끌 때 바꾼다", Updater.version(of: app) == "0.9.2" && (try? Updater.signer(of: app)) != nil, Updater.version(of: app))
        let kept2 = Settings.store.object(forKey: "updated") as? [String: Any]; check("다음에 켤 때 알릴 것을 적어 둔다", kept2?["version"] as? String == "0.9.2" && kept2?["text"] as? String == "- **시험** 배포" && kept2?["asked"] as? Bool == false, kept2 as Any); check("받은 파일을 남기지 않는다", !FileManager.default.fileExists(atPath: new.deletingLastPathComponent().path))
        let late = made("good"); await late.check(); check("바꾼 뒤에는 새로 받을 것이 없다", late.state == .none && late.problem.isEmpty, (late.state, late.problem))
        try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: app.deletingLastPathComponent().path); let fixed = made("newer"); await fixed.check()
        check("바꿀 수 없는 자리에 있으면 새 버전이 나왔다고만 알린다", fixed.state == .manual("0.9.9") && fixed.staged == nil, fixed.state); try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: app.deletingLastPathComponent().path)
    }
}

/// 마우스로 파일을 끌어 온 것처럼 창에 알린다. AppKit처럼 그 자리에서 가장 앞에 있는, 그 종류를 받겠다고 한 화면에 준다.
@MainActor
private final class Drag: NSObject, @preconcurrency NSDraggingInfo {
    let draggingPasteboard: NSPasteboard, draggingLocation: NSPoint, draggingDestinationWindow: NSWindow?
    init(_ b: NSPasteboard, _ p: NSPoint, _ w: NSWindow) { draggingPasteboard = b; draggingLocation = p; draggingDestinationWindow = w }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    let draggingSequenceNumber = Int.random(in: 1...1_000_000)
    var draggingFormation = NSDraggingFormation.default, animatesToDestination = false, numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to p: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for v: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}

    static func drop(_ files: [URL], at p: NSPoint, on w: NSWindow) -> Bool {
        let b = NSPasteboard(name: .init("askall-drag-\(getpid())")); b.clearContents(); b.writeObjects(files as [NSURL])
        let kinds = Set(b.types ?? []), d = Drag(b, p, w)
        func all(_ v: NSView) -> [NSView] { v.isHidden ? [] : v.subviews.reversed().flatMap(all) + [v] }
        guard let root = w.contentView, let v = all(root).first(where: { v in v.registeredDraggedTypes.contains { t in kinds.contains(t) || kinds.contains { UTType($0.rawValue)?.conforms(to: UTType(t.rawValue) ?? .appleArchive) == true } } && v.convert(v.bounds, to: nil).contains(p) }) else { return false }
        guard v.draggingEntered(d) != [] else { print("      받지 않음: \(type(of: v))"); return false }
        _ = v.draggingUpdated(d); guard v.prepareForDragOperation(d) else { return false }
        let ok = v.performDragOperation(d); v.concludeDragOperation(d); return ok
    }
}
