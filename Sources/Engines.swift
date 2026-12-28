import AppKit
import os

/// SolarWorks와 Hermes를 원래 프로그램에서 쓰는 것과 같은 도구로 실행하고, 승인이 필요한 작업은 화면에서 묻는다.
/// - Hermes: ACP(Agent Client Protocol, 줄 단위 JSON-RPC)
/// - SolarWorks: 로그인과 서버 실행은 ACP, 대화는 그 서버의 HTTP API(SolarServer.swift). ACP 대화에는 브라우저·터미널·문서 등이 빠져 있다.
@MainActor
final class AgentEngine: ObservableObject {
    enum Kind { case solar, hermes }
    enum Phase: Equatable { case idle, running, done, failed }
    struct Tool: Identifiable, Equatable { let id: String; var title: String; var status: String }
    struct Permission: Identifiable {
        let id: String, call: String?, title: String      // call: 승인을 기다리는 도구
        let what: (detail: String, more: String)          // 실행할 명령과, 함께 온 나머지 값
        var free = false                                  // 샌드박스 밖에서 실행하겠다는 요청
        let options: [(id: String, name: String, kind: String)]
        let answer: (String?) -> Void          // nil이면 취소
    }
    /// 질문 하나와 그 답
    struct Turn: Identifiable, Equatable {
        var id = UUID().uuidString
        var question = "", given: [URL] = [], answer = "", tools: [Tool] = [], files: [URL] = [], status = "", failed = false, elapsed: Double?          // given: 질문에 붙인 파일
    }

    let kind: Kind
    @Published var history: [Turn] = []
    @Published var question = ""
    @Published private(set) var given: [URL] = []      // 질문에 붙인 파일. 작업 폴더에 있는 사본이다
    @Published var queued: [Ask] = []   // 답하는 중에 이어서 물은 것. 앞 답이 끝나면 차례로 보낸다
    @Published var answer = ""             // 화면에 보이는 답. 받는 중에는 text를 모아서 옮긴다
    @Published var status = ""
    @Published var phase = Phase.idle
    @Published var elapsed: Double?
    @Published var tools: [Tool] = []
    @Published var permissions: [Permission] = []
    @Published var files: [URL] = []       // 답변에서 만들었거나 답변에 적힌 파일
    @Published var model = ""             // 지금 설정된 모델. 대화를 시작하면 프로그램이 알려 준 값으로 바뀐다
    @Published var signingIn = false
    @Published var signInCode: String?
    @Published var signInURL: URL?
    @Published private(set) var signedIn = Settings.store.bool(forKey: "solarSignedIn")      // 지난번에 확인한 것
    @Published private(set) var needsLogin = false      // 로그인해야 답할 수 있다. 로그인하면 못 보낸 질문을 보낸다
    @Published private(set) var missing = false         // 프로그램이 설치되어 있지 않다
    @Published private(set) var tired = false           // Hermes: 도구를 한도까지 써서 멈췄다. 이어서 할지는 사람이 정한다
    @Published private(set) var needsModel: String?     // Hermes: 쓸 모델을 고르지 않아 답하지 못했다. 터미널에서 고르는 명령이다
    @Published private(set) var hasKey = true           // SolarWorks: 로그인하지 않아도 쓸 수 있는 Upstage 키가 있다

    private var leaving: Task<Void, Never>?          // 끄기 시작한 프로그램이 다 끝날 때까지
    private(set) var helper: Helper?
    private var ready: Task<Helper, Error>?
    private var program = ""            // 켠 프로그램의 위치
    private var launched = 0            // 몇 번째로 켠 프로그램인가
    private var server: SolarServer?
    private var solarTask: Task<Void, Error>?
    private var text = "" { didSet { show() } }      // 지금까지 받은 답
    private var showing = false         // 화면으로 옮길 때를 기다리는 중
    private var settling = false        // 답이 끝나고 파일을 찾는 중. 그다음에 줄 선 질문을 보낸다
    private var finished = ""           // SolarWorks: 끝난 문단. 뒤에 작성 중인 문단(미리보기)이 붙는다
    private var jobs: [String: String] = [:]      // SolarWorks: 배경에서 도는 작업과 그 종류
    private var problem = ""            // SolarWorks: 답하다가 난 오류
    private var runID = 0               // 질문이 바뀌면 이전 답은 버린다
    private var session: String?        // 이어서 물으면 같은 대화를 쓴다. 새 대화를 시작할 때만 닫는다
    private var sessionOn = 0           // 그 대화를 연 프로그램(launched)
    private var lastSeq = 0             // SolarWorks: 마지막으로 받은 이벤트 번호
    private var startup: Task<Void, Never>?       // SolarWorks: 질문을 보내는 중
    private var interrupting: Task<Void, Never>?  // SolarWorks: 중지를 보내는 중
    private var starting: Date?         // 프로그램을 켜기 시작한 때
    private var forgot = false          // Hermes: 지난 대화를 불러오지 못했다
    private var prompting = 0           // Hermes: 아직 끝나지 않은 질문 수
    private var accepting = false       // Hermes: 지금 오는 글이 이번 질문의 답인가
    private var breakBeforeText = false
    private var canClose = false

    init(_ kind: Kind) { self.kind = kind; readModel(); Task { await check() } }

    var name: String { kind == .solar ? "SolarWorks" : "Hermes" }
    private var log: Logger { kind == .solar ? Log.solar : Log.hermes }

    /// 대화를 시작하기 전에 이름표에 보일 모델
    func readModel() {
        guard session == nil, let m = kind == .solar ? ModelChoice.solar()?.id : ModelChoice.hermes(), m != model else { return }
        if kind == .solar || ModelChoice.name(m) != ModelChoice.name(model) { model = m }
    }

    /// 프로그램이 설치되어 있는지 확인한다
    func check() async { missing = await locate() == nil; hasKey = Self.upstageKey() != nil }

    /// 실행 파일과 환경 변수. Hermes는 터미널에서 실행할 때와 같은 환경을, SolarWorks는 앱에서 실행할 때와 같은 환경을 준다.
    private func locate() async -> (program: String, env: [String: String])? {
        let shell = await LoginShell.environment(again: missing)
        var env = kind == .hermes ? shell : ProcessInfo.processInfo.environment, program: String?
        env["PATH"] = shell["PATH"]
        switch kind {
        case .hermes: program = LoginShell.find("hermes", in: shell)
        case .solar:
            // 이름만 SolarWorks인 다른 앱을 실행하지 않도록 응용 프로그램 폴더에서만 찾는다
            program = ["", NSHomeDirectory()].map { $0 + "/Applications/SolarWorks.app/Contents/Resources/bin/solar" }.first { FileManager.default.isExecutableFile(atPath: $0) }
        }
        #if STRESS
        program = ProcessInfo.processInfo.environment[kind == .hermes ? "STRESS_HERMES" : "STRESS_SOLAR"] ?? program
        if program == "none" { program = nil }
        #endif
        return program.map { ($0, env) }
    }

    // MARK: 질문

    /// 지금 대화에 이어서 묻는다. 답하는 중이면 줄을 세운다. fresh면 새 대화로 시작한다.
    func ask(_ q: String, files attached: [URL] = [], fresh: Bool = false) {
        guard !missing else { return }
        if fresh { newChat() }
        if phase == .running || settling || signingIn { queued.append(Ask(q, attached)); return }
        stop()
        if !question.isEmpty { history.append(Turn(question: question, given: given, answer: answer, tools: tools, files: files, status: status, failed: phase == .failed, elapsed: elapsed)) }
        let id = runID, started = Date()
        question = q; given = Attach.give(attached, to: kind == .solar ? .solar : .hermes); text = ""; answer = ""; tools = []; files = []; status = "생각하는 중…"; elapsed = nil; breakBeforeText = false; accepting = false; forgot = false; tired = false; needsModel = nil
        phase = .running
        Task {
            do { if kind == .solar { try await askSolar(q, id: id, started: started) } else { try await askHermes(q, id: id, started: started) } }
            catch {
                guard id == runID else { return }
                log.error("\(error.localizedDescription, privacy: .private)")
                needsModel = kind == .hermes && Self.lacksModel(error.localizedDescription) ? LoginShell.typed(program) + " model" : nil
                if needsModel != nil { reset() }          // 고른 뒤에 새로 켜야 바뀐 설정을 읽는다
                fail(needsModel != nil ? "Hermes에서 쓸 모델을 아직 고르지 않았습니다. 터미널에서 아래 명령으로 고른 뒤 다시 물어 주세요. Hermes 앱에서 골라도 됩니다." : error.localizedDescription)
            }
        }
    }
    /// "Hermes is not connected to any AI provider yet. Run `hermes model` to pick one …"
    static func lacksModel(_ message: String) -> Bool { message.range(of: "not connected to any AI provider|No (LLM|inference) provider configured", options: .regularExpression) != nil }

    /// 답하지 못한 질문을 다시 보낸다
    func retry() { if phase != .running, !question.isEmpty { let q = question; question = ""; ask(q, files: given) } }

    /// 받은 답을 화면으로 옮긴다. 글자가 올 때마다 그리면 긴 답에서 느려지므로 모아서 옮기고, 길수록 뜸하게 옮긴다.
    private func show() {
        guard !showing, phase == .running else { return }
        showing = true
        Task {
            try? await Task.sleep(for: .milliseconds(60 + text.utf8.count / 300))
            showing = false
            if phase == .running, answer != text { answer = text }
        }
    }

    private func askNext() { if !queued.isEmpty { let a = queued.removeFirst(); ask(a.text, files: a.files) } }

    func newChat() {
        queued = []
        stop()
        closeSession()
        history = []; question = ""; given = []; text = ""; answer = ""; tools = []; files = []; status = ""; elapsed = nil; phase = .idle
        needsLogin = false; tired = false; needsModel = nil
        readModel()
    }

    private func askHermes(_ q: String, id: Int, started: Date) async throws {
        // 답하는 중에 이어서 물으면 Hermes가 질문을 쌓아 두므로, 멈춘 앞 질문이 끝나기를 기다린다
        for _ in 0..<Int(150 * Helper.patience) where prompting > 0 && session != nil { try? await Task.sleep(for: .milliseconds(100)); if id != runID { return } }
        if prompting > 0, session != nil { log.error("중지에 답하지 않아 다시 켬"); reset() }       // 대화는 저장되어 있어 이어진다
        let h = try await connect()
        guard id == runID else { return }
        if let s = session, sessionOn != launched {         // 그사이 Hermes가 다시 켜졌으면 저장된 대화를 불러온다
            let loaded = try await h.call("session/load", ["sessionId": s, "cwd": workDir.path, "mcpServers": []], within: 90)
            if loaded.isEmpty { log.error("지난 대화가 없어 새로 시작함"); session = nil; forgot = !history.isEmpty } else { sessionOn = launched }        // 없는 대화면 빈 답이 온다
            guard id == runID else { return }
        }
        if session == nil {
            let new = try await h.call("session/new", ["cwd": workDir.path, "mcpServers": []], within: 90)
            guard let s = new["sessionId"] as? String else { throw Failure(message: "대화를 시작하지 못했습니다.") }
            guard id == runID else {        // 그사이 새 질문이 왔으면 이 대화는 바로 닫는다
                if canClose { h.send(["id": "close-\(s)", "method": "session/close", "params": ["sessionId": s]]) }
                return
            }
            session = s; sessionOn = launched
            model = (new["models"] as? [String: Any])?["currentModelId"] as? String ?? model
        }
        let attached = given, shown = await Task.detached(priority: .userInitiated) { attached.compactMap { Attach.picture($0) } }.value
        guard id == runID else { return }
        accepting = true; prompting += 1
        defer { prompting -= 1 }
        func prompt(_ t: String, _ more: [[String: Any]] = []) async throws -> String { try await h.call("session/prompt", ["sessionId": session!, "prompt": [["type": "text", "text": t]] + more])["stopReason"] as? String ?? "" }
        // 그림은 모델에 바로 보이고, 다른 파일은 위치를 알려 주어 Hermes가 읽게 한다
        var reason = try await prompt(Attach.listed(q, attached.map(\.path)), shown.map { ["type": "image", "data": $0.data.base64EncodedString(), "mimeType": $0.type] })
        if id == runID, tired { accepting = true; status = "지금까지 한 일을 정리하는 중…"; reason = try await prompt(Self.wrapUp) }
        guard id == runID else { return }
        if reason == "refusal", text.isEmpty { session = nil }       // Hermes가 모르는 대화다. 다음 질문은 새로 시작한다
        finish(reason, since: started)
    }

    /// 질문 하나에 쓰는 도구의 한도. Hermes는 다른 곳에서 쓰면 설정(max_turns)대로 90번쯤에서 멈추고 한 일을 정리한다.
    /// ACP에는 그 한도가 걸리지 않아서, 같은 파일을 고치고 확인하는 일을 네 시간 가까이 되풀이한 적이 있다. 그래서 여기서 똑같이 한다.
    static let enough = 100, goOn = "이어서 해 주세요"
    private static let wrapUp = "도구를 \(enough)번 써서 여기서 멈췄습니다. 이제 도구를 쓰지 말고, 지금까지 한 일과 남은 일을 짧게 정리해 주세요. 만든 파일은 전체 경로로 적어 주세요. 제가 처음에 물은 언어로 답해 주세요."

    /// 도구를 한도까지 썼으면 멈춘다. 하나가 끝난 때에 멈춘다(여럿을 한꺼번에 불렀으면 다음 것이 막 시작했을 수 있다). 정리하라고 했는데도 도구를 계속 쓰면 그것도 멈춘다.
    private func countTools() {
        guard let s = session, tools.filter({ $0.status == "completed" || $0.status == "failed" }).count >= Self.enough + (tired ? 10 : 0) else { return }
        tired = true; accepting = false          // 멈추면서 오는 글은 답이 아니다
        for p in permissions { p.answer(nil) }
        permissions = []; status = "도구를 \(Self.enough)번 써서 멈추는 중…"
        helper?.send(["method": "session/cancel", "params": ["sessionId": s]])
        let id = runID
        Task { try? await Task.sleep(for: .seconds(15 * Helper.patience)); if id == runID, !accepting, phase == .running { stop() } }          // 멈추라는 말에 답이 없다. 다음 질문에서 새로 켠다
    }

    private func askSolar(_ q: String, id: Int, started: Date) async throws {
        finished = ""; problem = ""; jobs = [:]
        let before = startup
        let opening = Task { () -> SolarTurn in
            await before?.value                         // 앞 질문을 보내던 중이면 순서를 지킨다
            await interrupting?.value
            let old = helper != nil
            do { return try await startSolar(q, id: id) } catch let e as Failure where e.lost && old && id == runID {
                log.error("서버에 닿지 않아 다시 켬")
                reset()                                  // 쉬는 동안 서버가 꺼졌으면 한 번 다시 띄운다. 대화는 저장되어 있어 이어진다
                return try await startSolar(q, id: id)
            }
        }
        startup = Task {
            guard let t = try? await opening.value, id != runID else { return }
            await server?.interrupt(t.session)           // 보내는 사이에 중지했으면 방금 보낸 질문도 멈춘다
        }
        let turn = try await opening.value
        guard id == runID else { return }
        let reader = Task {
            var waiting: Task<Void, Never>?
            defer { waiting?.cancel() }
            for try await e in turn.events {
                guard id == runID else { return }
                if let n = e["seq"] as? Int { lastSeq = max(lastSeq, n) }
                let type = e["type"] as? String
                if type == "session.status_terminated" || type == "session.deleted" { throw Failure(message: SolarServer.closed, code: 404) }
                let reason = (e["stop_reason"] as? [String: Any])?["type"] as? String ?? ""
                guard type == "session.status_idle", reason != "requires_action" else {
                    waiting?.cancel(); solarEvent(e, session: turn.session)
                    if type == "span.job_ended", answer == text, !jobs.values.contains("agent"), status == Self.delegated {
                        // 보고를 받으면 SolarWorks가 스스로 이어서 답한다. 이미 확인한 보고라 더 할 말이 없으면 여기서 끝낸다
                        waiting = Task { try? await Task.sleep(for: .seconds(15 * Helper.patience)); if !Task.isCancelled, id == runID { finish("end_turn", since: started) } }
                    }
                    continue
                }
                if reason == "end_turn", jobs.values.contains("agent") { status = Self.delegated; answer = text; continue }
                finish(reason, since: started)
                if reason != "end_turn" || jobs.isEmpty { return }        // 배경에서 도는 명령이 있으면 끝난 뒤에 이어서 답할 수 있다
            }
            if id == runID, phase == .running { throw Failure(message: "SolarWorks와 연결이 끊어졌습니다. 다시 물으면 이어집니다.") }
        }
        solarTask = reader
        do { try await reader.value } catch {
            if (error as? Failure)?.code == 404 { session = nil }
            if id == runID, phase == .running { throw error }
        }
    }
    private static let delegated = "하위 에이전트를 기다리는 중…"

    private typealias SolarTurn = (session: String, events: AsyncThrowingStream<[String: Any], Error>)
    private func startSolar(_ q: String, id: Int) async throws -> SolarTurn {
        _ = try await connect()
        guard id == runID else { throw CancellationError() }
        guard let server else { throw Failure(message: "SolarWorks와 연결이 끊어졌습니다.") }
        if session == nil {
            let made = try await server.newSession(title: q, approval: Self.approval)
            guard id == runID else { throw CancellationError() }      // 그사이 새 질문이 왔다
            session = made.id; model = made.model ?? model; lastSeq = 0
        }
        let s = session!
        do { return (s, try await server.ask(q, files: given.map(Attach.path), session: s, after: lastSeq) { id == self.runID }) }
        catch let e as Failure where e.code == 404 || e.code == 409 { session = nil; throw Failure(message: SolarServer.closed) }
    }

    private func solarEvent(_ e: [String: Any], session: String) {
        switch e["type"] as? String {
        case "event_delta":
            guard let t = e["delta"] as? String ?? (e["delta"] as? [String: Any])?["text"] as? String else { return }
            text += (text == finished && !finished.isEmpty ? "\n\n" : "") + t; quiet()
        case "agent.message":
            let t = (e["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined()
            if !t.isEmpty { finished += (finished.isEmpty ? "" : "\n\n") + t; quiet() }
            text = finished
            if phase == .done { answer = text }          // 답이 끝난 뒤에 배경 작업의 결과가 왔다
        case "agent.tool_use", "agent.mcp_tool_use":
            let id = e["type"] as? String == "agent.tool_use" ? e["tool_use_id"] as? String : e["id"] as? String
            guard let id, !tools.contains(where: { $0.id == id }) else { return }
            tools.append(Tool(id: id, name: e["name"] as? String ?? "도구", input: e["input"] as? [String: Any] ?? [:], status: "in_progress"))
            status = "도구 사용 중…"
        case "agent.tool_result", "agent.mcp_tool_result":
            let id = e["tool_use_id"] as? String ?? e["mcp_tool_use_id"] as? String ?? ""
            permissions.removeAll { $0.call == id }          // SolarWorks 앱에서 답했으면 카드를 치운다
            if let i = tools.firstIndex(where: { $0.id == id }) { tools[i].status = e["is_error"] as? Bool == true ? "failed" : "completed" }
            if permissions.isEmpty { status = "생각하는 중…" }
        case "session.status_idle", "session.thread_status_idle":       // thread: spawn_agent로 만든 하위 에이전트
            let events = (e["stop_reason"] as? [String: Any])?["event_ids"] as? [String] ?? []
            for id in events { askIfNeeded(id, session: e["session_thread_id"] as? String ?? session) }
        case "span.job_started":
            if let j = e["job_id"] as? String, !(e["parent_job_id"] is String) { jobs[j] = e["kind"] as? String ?? "" }
        case "span.job_ended":
            if let j = e["job_id"] as? String { jobs[j] = nil }
        case "span.artifact_saved":
            guard let id = (e["artifact"] as? [String: Any])?["id"] as? String, let server else { return }
            let run = runID
            Task {
                guard let u = try? await server.download(artifact: id, to: workDir.appendingPathComponent("artifacts")), run == runID else { return }
                files.removeAll { $0.lastPathComponent == u.lastPathComponent }; files.append(u)
            }
        case "session.error":
            guard let x = e["error"] as? [String: Any], let m = x["message"] as? String else { return }
            status = m
            if x["type"] as? String != "mcp_connection_failed_error" { problem = m }
            if x["type"] as? String == "login_required" { setSignedIn(false) }
        default: break
        }
    }

    /// 도구 호출이 답을 기다린다. SolarWorks가 스스로 허용하지 않은 것만 승인 카드로 묻는다.
    private func askIfNeeded(_ event: String, session: String) {
        guard let server, !permissions.contains(where: { $0.id == event }) else { return }
        let run = runID
        Task {
            for turn in 0..<12 {                 // 위험 판정이 늦거나 오지 않으면 10초쯤 뒤에 직접 묻는다
                try? await Task.sleep(for: .milliseconds(turn == 0 ? 150 : 900))
                guard run == runID, phase == .running else { return }
                let call: (name: String, input: [String: Any], id: String, risky: Bool?)?
                do { call = try await server.pendingCall(event, session: session) } catch { continue }
                guard run == runID, phase == .running else { return }
                guard let call else { return }   // 이미 답했다
                guard call.risky == true || Self.approval != "auto" || turn == 11 else { continue }
                guard !permissions.contains(where: { $0.id == event }) else { return }
                addPermission(Permission(id: event, call: call.id, title: call.name, what: Self.shown(call.input), free: call.input["escalate"] as? Bool == true,
                    options: [("allow", "한 번 허용", "allow_once"), ("reject", "거절", "reject_once")],
                    answer: { server.confirm(call.id, session: session, allow: $0 == "allow") }))
                return
            }
        }
    }

    #if STRESS
    static let approval = ProcessInfo.processInfo.environment["STRESS_MODE"] ?? "auto"
    #else
    static let approval = "auto"
    #endif

    /// 승인 카드에 보일 내용. 명령은 쓰인 그대로 보이고, 함께 온 나머지 값도 빠뜨리지 않는다.
    /// 파일 위치 같은 짧은 값이 긴 내용에 밀려 가려지지 않게 짧은 것부터 보이고, 여러 줄인 값은 들여 써서 다른 값처럼 보이지 않게 한다.
    static func shown(_ input: [String: Any]) -> (detail: String, more: String) {
        func text(_ v: Any) -> String {
            v as? String ?? (try? JSONSerialization.data(withJSONObject: v, options: [.withoutEscapingSlashes, .sortedKeys, .fragmentsAllowed])).map { String(decoding: $0, as: UTF8.self) } ?? "\(v)"
        }
        let command = input["command"] as? String ?? ""
        let rest = input.filter { !($0.value is NSNull) && $0.value as? String != "" && ($0.key != "command" || command.isEmpty) }.map { (key: $0.key, text: text($0.value)) }
            .sorted { ($0.text.count, $0.key) < ($1.text.count, $1.key) }
            .map { k, v in
                let lines = v.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map { String($0) }
                return k.split(whereSeparator: \.isNewline).joined(separator: " ") + ":" + (lines.count > 1 ? "\n    " + lines.joined(separator: "\n    ") : " " + v)
            }.joined(separator: "\n")
        return command.isEmpty ? (rest, "") : (command, rest)
    }

    /// 글이 오기 시작하면 "생각하는 중" 같은 안내를 지운다
    private func quiet() { if !status.isEmpty { status = "" } }

    /// 승인 카드를 보인다. 다른 앱을 쓰고 있으면 Dock의 아이콘을 한 번 튀게 한다.
    private func addPermission(_ p: Permission) {
        permissions.append(p); status = "승인을 기다리는 중…"
        if !NSApplication.shared.isActive { NSApplication.shared.requestUserAttention(.informationalRequest) }
    }

    /// 지금 답을 멈춘다. 줄 선 질문이 있으면 그 질문으로 넘어간다.
    func stop() {
        runID += 1; accepting = false
        solarTask?.cancel(); solarTask = nil
        let next = settling || phase == .running
        settling = false
        guard phase == .running else { if next { askNext() }; return }
        if kind == .solar {                 // 중지하면 기다리던 승인도 함께 취소된다
            if let s = session, let server {
                let agents = jobs.filter { $0.value == "agent" }.map(\.key)
                interrupting = Task { await server.interrupt(s, jobs: agents) }
            }
        } else {
            for p in permissions { p.answer(nil) }
            if let s = session { helper?.send(["method": "session/cancel", "params": ["sessionId": s]]) }
        }
        if let starting, Date().timeIntervalSince(starting) > 15 { reset() }        // 켜지다가 멈춘 것 같으면 다음 질문에서 새로 켠다
        permissions = []
        for i in tools.indices where tools[i].status != "completed" && tools[i].status != "failed" { tools[i].status = "failed" }
        answer = text; phase = .idle; status = "중지됨"
        askNext()
    }

    private func closeSession() {
        if let s = session, canClose, kind == .hermes, sessionOn == launched { helper?.send(["id": "close-\(s)", "method": "session/close", "params": ["sessionId": s]]) }
        session = nil
    }

    /// 승인 창의 답. option이 nil이면 취소로 답한다.
    func reply(_ p: Permission, option: String?) {
        permissions.removeAll { $0.id == p.id }
        p.answer(option)
        if permissions.isEmpty, phase == .running { status = "생각하는 중…" }
    }

    /// 프로그램이 끝날 때까지 기다린다
    func quit() async {
        queued = []; stop()
        // Hermes가 실행하던 명령을 멈출 때까지 기다린다. 바로 닫으면 명령만 남아 계속 돈다
        for _ in 0..<25 where prompting > 0 && helper?.alive == true { try? await Task.sleep(for: .milliseconds(100)) }
        closeSession(); reset()
        await leaving?.value
    }

    /// 하는 일이 없으면 프로그램을 끈다. 대화는 저장되어 있어 다시 물으면 이어진다. 아직 일하는 중이면 false.
    func rest() -> Bool {
        guard phase != .running, queued.isEmpty, !settling, !signingIn, jobs.isEmpty, prompting == 0 else { return false }
        reset(); return true
    }

    /// 프로그램과의 연결을 끊는다. 다음 질문 때 새로 켠다.
    private func reset() {
        ready?.cancel(); ready = nil
        if let helper { leaving = helper.close() }; helper = nil
        server?.cleanup(); server = nil
    }

    // MARK: 로그인

    /// SolarWorks 로그인. 브라우저가 열리고 로그인은 사용자가 직접 한다. 하던 대화는 로그인한 뒤에 이어진다.
    func signIn() {
        guard kind == .solar, !signingIn else { return }
        let waiting = queued
        queued = []; stop(); reset(); queued = waiting          // 줄 선 질문은 로그인한 뒤에 보낸다
        let before = (phase, status), again = needsLogin
        signingIn = true; signInCode = nil; signInURL = nil; status = "브라우저를 여는 중…"
        Task {
            var done = false
            do {
                let h = try await connect()
                try await h.call("authenticate", ["methodId": "browser"])
                setSignedIn(true); needsLogin = false; done = true
                status = question.isEmpty ? "로그인했습니다" : ""
            } catch is CancellationError { (phase, status) = before }
            catch { status = "로그인하지 못했습니다: \(error.localizedDescription)" }
            signingIn = false; signInCode = nil
            reset()                      // 다음 질문부터 로그인한 계정으로 새로 연결한다
            if done, again, !question.isEmpty { retry() } else if !needsLogin { askNext() }      // 못 보낸 질문부터 보낸다
        }
    }
    func cancelSignIn() { reset() }

    private func setSignedIn(_ yes: Bool) {
        guard signedIn != yes else { return }
        signedIn = yes; Settings.store.set(yes, forKey: "solarSignedIn")
    }

    /// 로그인 주소와 확인 코드는 stderr로 나온다 ("Verification code: ABCD-EFGH")
    private func readSignInCode(_ text: String) {
        if let r = text.range(of: #"Verification code: \S+(?=\s)"#, options: .regularExpression) {
            signInCode = String(text[r].dropFirst("Verification code: ".count))
            status = "브라우저의 승인을 기다리는 중…"
        }
        if let r = text.range(of: #"https://\S+(?=\s)"#, options: .regularExpression) { signInURL = URL(string: String(text[r])) }
    }

    // MARK: 끝

    private func finish(_ reason: String, since: Date) {
        permissions = []; accepting = false
        for i in tools.indices where tools[i].status == "in_progress" || tools[i].status == "pending" { tools[i].status = "completed" }
        if text.isEmpty, !tired { return fail(!problem.isEmpty ? problem : reason == "end_turn" ? "빈 답변이 왔습니다." : "답변 없이 끝났습니다 (\(reason)).") }
        answer = text; phase = .done; elapsed = elapsed ?? Date().timeIntervalSince(since)
        status = tired ? "도구를 \(Self.enough)번 써서 멈췄습니다. 같은 일을 되풀이하고 있었을 수 있습니다." : reason != "end_turn" ? "중간에 끝났습니다: " + (problem.isEmpty ? reason : problem) : forgot ? "앞 대화를 불러오지 못해 새 대화로 답했습니다." : ""
        let id = runID
        settling = true
        Task {
            let found = await MadeFiles.find(in: answer, since: since, workDir: workDir)
            if !queued.isEmpty { try? await Task.sleep(for: .milliseconds(200)) }        // 막 만든 문서를 받을 틈을 둔다
            guard id == runID else { return }
            for u in found where !files.contains(where: { $0.lastPathComponent == u.lastPathComponent }) { files.append(u) }
            settling = false; askNext()
        }
    }
    private func fail(_ message: String) {
        answer = text; phase = .failed; status = message; permissions = []; accepting = false
        if !needsLogin, needsModel == nil { askNext() }
    }

    // MARK: 연결

    /// 켜져 있으면 그대로 쓰고, 꺼져 있으면 켠다
    private func connect() async throws -> Helper {
        if let ready, helper?.alive != false { return try await ready.value }
        reset()
        let t = Task { try await launch() }
        ready = t
        do { return try await t.value } catch { if ready == t { reset() }; throw error }
    }

    private func launch() async throws -> Helper {
        starting = Date(); defer { starting = nil }
        let found = await locate()
        try Task.checkCancellation()
        missing = found == nil
        guard let (program, env) = found else { throw Failure(message: "\(name)가 설치되어 있지 않습니다.") }
        guard kind == .solar, !signingIn else { return try await open(program, env) }
        do {
            let h = try await open(program, env)
            setSignedIn(true); needsLogin = false
            return h
        } catch let e as Failure where e.code == -32000 {        // 로그인하지 않았다. Upstage 키가 있으면 웹 검색만 빼고 쓸 수 있다
            setSignedIn(false)
            guard let key = Self.upstageKey() else { needsLogin = true; throw Failure(message: "SolarWorks에 로그인해야 답할 수 있습니다.") }
            helper?.close(); server?.cleanup()
            return try await open(program, env.merging(["UPSTAGE_API_KEY": key]) { $1 })
        }
    }

    private func open(_ program: String, _ env: [String: String]) async throws -> Helper {
        try Task.checkCancellation()
        var env = env
        self.program = program
        let server = kind == .solar && !signingIn ? try SolarServer(solar: program) : nil
        self.server = server
        if let server { env["SOLAR_SERVER_BIN"] = server.launcher.path }
        let h = try Helper(name, program, ["acp"], env: env, cwd: workDir)
        helper = h; launched += 1
        h.received = { [weak self] in self?.received($0, $1, $2) }
        h.printed = { [weak self] in if self?.signingIn == true { self?.readSignInCode($0) } }
        let hello = try await h.call("initialize", [
            "protocolVersion": 1,
            "clientCapabilities": ["fs": ["readTextFile": false, "writeTextFile": false], "terminal": false],
            "clientInfo": ["name": "ask-all", "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"],
        ], within: 60)
        canClose = ((hello["agentCapabilities"] as? [String: Any])?["sessionCapabilities"] as? [String: Any])?["close"] != nil
        if let server {          // 이 ACP 대화는 서버를 켜 두는 용도로만 쓴다
            try await h.call("session/new", ["cwd": workDir.path, "mcpServers": []], within: 60)
            try await server.connect(workDir: workDir)
        }
        log.info("켜짐")
        return h
    }

    private func received(_ method: String, _ rpc: Any?, _ params: [String: Any]) {
        if method == "session/update" {
            if accepting, let s = session, params["sessionId"] as? String == s, let u = params["update"] as? [String: Any] { update(u) }
        } else if let rpc {
            if method == "session/request_permission" { askPermission(rpc, params) }
            else { helper?.send(["id": rpc, "error": ["code": -32601, "message": "지원하지 않는 요청"]]) }
        }
    }

    private func update(_ u: [String: Any]) {
        switch u["sessionUpdate"] as? String {
        case "agent_message_chunk":
            guard let t = (u["content"] as? [String: Any])?["text"] as? String, !t.isEmpty else { return }
            text += (breakBeforeText && !text.isEmpty ? "\n\n" : "") + t
            breakBeforeText = false; quiet()
        case "tool_call":
            let id = u["toolCallId"] as? String ?? UUID().uuidString
            let title = u["title"] as? String ?? "도구"
            tools.append(Tool(id: id, title: title, status: u["status"] as? String ?? "in_progress"))
            breakBeforeText = true
            status = "도구 사용 중…"
        case "tool_call_update":
            // 오래 답하지 않아 Hermes가 스스로 거절했으면 승인 카드를 치운다
            if let s = u["status"] as? String, s == "completed" || s == "failed", let c = u["toolCallId"] as? String { permissions.removeAll { $0.call == c } }
            guard let i = tools.firstIndex(where: { $0.id == u["toolCallId"] as? String }) else { return }
            if let t = u["title"] as? String { tools[i].title = t }
            if let s = u["status"] as? String { tools[i].status = s }
            if tools.allSatisfy({ $0.status == "completed" || $0.status == "failed" }) { status = "생각하는 중…" }
            countTools()
        default: break
        }
    }

    private func askPermission(_ rpc: Any, _ params: [String: Any]) {
        let call = params["toolCall"] as? [String: Any] ?? [:]
        let options = (params["options"] as? [[String: Any]] ?? []).compactMap { o -> (id: String, name: String, kind: String)? in
            guard let id = o["optionId"] as? String else { return nil }
            return (id, o["name"] as? String ?? id, o["kind"] as? String ?? "")
        }
        // 이미 끝낸 대화의 요청은 바로 거절한다
        guard accepting, let s = session, params["sessionId"] as? String == s else {
            helper?.send(["id": rpc, "result": ["outcome": ["outcome": "cancelled"]]])
            return
        }
        var what = Self.shown(call["rawInput"] as? [String: Any] ?? [:])
        if what.detail.isEmpty { what.detail = (call["content"] as? [[String: Any]] ?? []).compactMap { ($0["content"] as? [String: Any])?["text"] as? String }.joined(separator: "\n") }
        let title = call["title"] as? String ?? tools.first { $0.id == call["toolCallId"] as? String }?.title ?? "작업"
        addPermission(Permission(id: UUID().uuidString, call: call["toolCallId"] as? String, title: title, what: what, options: options, answer: { [weak helper] option in
            let outcome: [String: Any] = option.map { ["outcome": "selected", "optionId": $0] } ?? ["outcome": "cancelled"]
            helper?.send(["id": rpc, "result": ["outcome": outcome]])
        }))
    }

    // MARK: 환경

    /// 파일을 만들거나 명령을 실행할 때의 기준 폴더
    var workDir: URL { WorkDir.of(kind == .solar ? .solar : .hermes) }

    /// ~/.upstage/credentials 를 실행할 때마다 읽는다. 앱은 키를 저장하지 않는다.
    private static func upstageKey() -> String? {
        #if STRESS
        if ProcessInfo.processInfo.environment["STRESS_NOKEY"] != nil { return nil }
        #endif
        guard let s = try? String(contentsOfFile: NSHomeDirectory() + "/.upstage/credentials", encoding: .utf8) else { return nil }
        for raw in s.split(whereSeparator: \.isNewline) {
            var l = raw.trimmingCharacters(in: .whitespaces)
            if l.hasPrefix("export ") { l = String(l.dropFirst(7)) }
            guard l.hasPrefix("UPSTAGE_API_KEY=") else { continue }
            let v = l.dropFirst(16).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            return v.isEmpty ? nil : v
        }
        return nil
    }
}

extension AgentEngine.Tool {
    /// 이름 뒤에 무엇을 했는지 붙인다. "web_search: 환율"
    init(id: String, name: String, input: [String: Any], status: String) {
        let hint = ["command", "url", "path", "query", "pattern", "text", "name", "title"].compactMap { input[$0] as? String }.first
            ?? ["queries", "urls", "args", "paths"].compactMap { (input[$0] as? [Any])?.map { "\($0)" }.joined(separator: " ") }.first
        self.init(id: id, title: hint.map { $0.isEmpty ? name : "\(name): \($0)" } ?? name, status: status)
    }
}
