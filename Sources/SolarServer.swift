import Foundation

/// SolarWorks 로컬 서버와 대화하는 HTTP 클라이언트. 규격은 서버의 /openapi.yaml에 있다.
///
/// 로그인과 서버의 시작·종료는 `solar acp`가 맡는다. 앱은 서버를 띄우는 스크립트(SOLAR_SERVER_BIN)만 끼워서
/// 데스크톱 앱과 같은 기능(브라우저·터미널·컴퓨터 제어 등)을 켜고, 이 실행에만 쓰는 접속 키를 하나 더한다.
@MainActor
final class SolarServer {
    let launcher: URL                       // SOLAR_SERVER_BIN으로 넘길 스크립트
    private let dir: URL                    // 사용자만 읽을 수 있는 임시 폴더
    private let key = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    private var base = ""
    private var agent = "", environment = ""
    private var models: Set<String> = []

    private static let http: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 60            // 서버가 15초마다 신호를 보내므로 승인을 오래 기다려도 끊기지 않는다
        c.timeoutIntervalForResource = 86_400
        c.connectionProxyDictionary = [:]           // 항상 이 컴퓨터 안의 서버
        return URLSession(configuration: c)
    }()

    init(solar: String) throws {
        let fm = FileManager.default, temp = fm.temporaryDirectory
        // 앱이 갑자기 꺼져 남은 폴더를 치운다. 이름의 숫자는 만든 앱의 프로세스 번호다.
        for old in (try? fm.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil)) ?? [] where old.lastPathComponent.hasPrefix("askall-") {
            if let pid = pid_t(old.lastPathComponent.components(separatedBy: "-")[1]), kill(pid, 0) != 0, errno == ESRCH { try? fm.removeItem(at: old) }
        }
        dir = temp.appendingPathComponent("askall-\(getpid())-\(UUID().uuidString)")
        launcher = dir.appendingPathComponent("server.sh")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard fm.createFile(atPath: dir.appendingPathComponent("key").path, contents: Data(key.utf8), attributes: [.posixPermissions: 0o600])
        else { throw Failure(message: "임시 파일을 만들지 못했습니다.") }
        // Upstage 키는 문서 인식(docparse)과 판정(decide) 도구에 필요하다. 파일에서 바로 읽고 저장하지 않는다.
        let script = #"""
        #!/bin/sh
        D="$(dirname "$0")"
        export TERMINAL_ENABLED=1 BROWSER_ENABLED=1 DESKTOP_CONTROL_ENABLED=1 VISION_SVG_ENABLED=1 CONNECT_MCP_ENABLED=1
        KEY="$(cat "$D/key")" && [ -n "$KEY" ] || exit 1
        export API_KEYS="$API_KEYS,$KEY:org_local:prj_default"
        [ -n "$UPSTAGE_API_KEY" ] || UPSTAGE_API_KEY="$(sed -nE "s/^(export )?UPSTAGE_API_KEY=[\"']?([^\"' ]*).*/\2/p" "$HOME/.upstage/credentials" 2>/dev/null | head -1)"
        [ -n "$UPSTAGE_API_KEY" ] && export UPSTAGE_API_KEY
        printf %s "$API_READY_FILE" > "$D/where"
        exec SOLAR_SERVER "$@"
        """#.replacingOccurrences(of: "SOLAR_SERVER", with: Self.quoted((solar as NSString).deletingLastPathComponent + "/solar-agent-server"))
        try script.write(to: launcher, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: launcher.path)
    }

    /// 셸에 글자 그대로 넘긴다
    static func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    /// 접속 키와 질문은 이 컴퓨터 안의 서버에만 보낸다
    static func isHere(_ address: String) -> Bool {
        guard let u = URL(string: address), u.scheme == "http", let h = u.host else { return false }
        return ["127.0.0.1", "localhost", "::1", "[::1]"].contains(h)
    }
    /// 문서 번호는 폴더 이름이 된다. 다른 폴더를 가리킬 수 있는 글자는 받지 않는다.
    static func isID(_ s: String) -> Bool { s.range(of: #"\A[A-Za-z0-9_-]{1,100}\z"#, options: .regularExpression) != nil }

    /// `solar acp`가 서버를 띄운 뒤 부른다. 주소를 읽고, 앱이 쓸 에이전트와 작업 폴더를 준비한다.
    func connect(workDir: URL) async throws {
        guard let where_ = try? String(contentsOf: dir.appendingPathComponent("where"), encoding: .utf8),
              let d = try? Data(contentsOf: URL(fileURLWithPath: where_)),
              let u = (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["base_url"] as? String
        else { throw Failure(message: "SolarWorks 서버를 시작하지 못했습니다.") }
        for f in ["key", "where"] { try? FileManager.default.removeItem(at: dir.appendingPathComponent(f)) }          // 서버가 읽었으니 키를 디스크에 남겨 두지 않는다
        guard Self.isHere(u) else { throw Failure(message: "SolarWorks 서버의 주소가 이 컴퓨터가 아닙니다.") }
        base = u
        let models = try await list("/v1/models")
        self.models = Set(models.compactMap { $0["id"] as? String })
        let model = (models.first { $0["default"] as? Bool == true || $0["is_default"] as? Bool == true } ?? models.first)?["id"] as? String
        guard let model else { throw Failure(message: "쓸 수 있는 모델이 없습니다. 로그인이 필요합니다.", code: Failure.signedOut) }
        // tools가 비면 서버의 모든 도구와 플러그인을 쓴다
        agent = try await reuse("/v1/agents", ["name": "Ask All", "model": model, "harness": "chat", "tools": []]) {
            $0["name"] as? String == "Ask All" && $0["model"] as? String == model
        }
        environment = try await reuse("/v1/environments", ["name": "Ask All", "config": ["type": "local", "workdir": workDir.path]]) {
            $0["name"] as? String == "Ask All" && ($0["config"] as? [String: Any])?["workdir"] as? String == workDir.path
        }
    }

    func newSession(title: String, approval: String) async throws -> (id: String, model: String?) {
        let s = try await send("POST", "/v1/sessions", ["agent": agent, "environment_id": environment, "title": String(title.prefix(60))])
        guard let id = s["id"] as? String else { throw Failure(message: "대화를 시작하지 못했습니다.") }
        // Auto: 위험하지 않은 작업은 SolarWorks가 허용하고 나머지는 화면에서 묻는다
        if approval == "auto" { _ = try await send("PUT", "/v1/sessions/\(id)/auto-approve", ["enabled": true]) }
        // SolarWorks 앱에서 지금 골라 둔 모델로 바꾼다. 이 계정에서 못 쓰는 모델이면 기본 모델로 둔다
        var agent = s["agent"] as? [String: Any]
        if let c = ModelChoice.solar(), models.contains(c.id) {
            var m = ["id": c.id]; m["effort"] = c.effort
            agent = try await send("POST", "/v1/sessions/\(id)", ["agent": ["model": m]])["agent"] as? [String: Any] ?? agent
        }
        return (id, agent?["model"] as? String ?? (agent?["model"] as? [String: Any])?["id"] as? String)
    }

    /// 질문을 보내고, 그 질문이 처리되기 시작한 뒤의 이벤트를 차례로 돌려준다.
    /// after: 이미 받은 마지막 이벤트 번호(이어서 물을 때 지난 답을 다시 받지 않게). 받은 것 중 마지막 하나는 겹쳐 받는다. 보낼 것이 없으면 서버가 응답을 15초쯤 늦게 시작한다.
    func ask(_ question: String, files: [String] = [], session: String, after: Int, wanted: () -> Bool) async throws -> AsyncThrowingStream<[String: Any], Error> {
        let path = "/v1/sessions/\(session)/events/stream?deltas=agent.message&after_seq="
        let first = try await open(request("GET", path + "\(max(0, after - 1))"))
        guard wanted() else { throw CancellationError() }
        var event: [String: Any] = ["type": "user.message", "content": [["type": "text", "text": question]]]
        if !files.isEmpty { event["file_refs"] = files.map { ["path": $0] } }          // 작업 폴더에서 본 위치. SolarWorks가 자기 도구로 읽는다
        let mine: String
        do { mine = try await post(session, event) }
        catch var e as Failure { if e.lost { e.code = 0 }; throw e }        // 받았는지 알 수 없다. 두 번 실행될 수 있으니 다시 보내지 않는다
        let again = { [weak self] (at: Int) async throws -> URLSession.AsyncBytes? in try await self?.open(self!.request("GET", path + "\(at)")) }
        return AsyncThrowingStream { c in
            let t = Task.detached {
                var bytes = first, at = after, tries = 0, begun = false
                while true {
                    do {
                        // bytes.lines는 답변 글 속의 U+2028 같은 문자에서도 줄을 끊어 이벤트를 놓친다
                        var line: [UInt8] = []
                        for try await b in bytes {
                            if b != 10 { line.append(b); continue }
                            if line.starts(with: Array("data:".utf8)), let e = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5))) as? [String: Any] {
                                if let n = e["seq"] as? Int { at = max(at, n); tries = 0 }
                                if begun { c.yield(e) } else { begun = e["type"] as? String == "user.message" && e["id"] as? String == mine && e["processed_at"] is String }
                            }
                            line.removeAll(keepingCapacity: true)
                        }
                        throw URLError(.networkConnectionLost)
                    } catch {
                        // 잠자기에서 깨어나거나 해서 끊기면 받던 곳부터 다시 잇는다
                        var problem = error, next: URLSession.AsyncBytes?
                        while next == nil, tries < 3, !Task.isCancelled, (problem as? URLError)?.code != .cancelled, (problem as? Failure)?.code != 404 {
                            tries += 1; try? await Task.sleep(for: .milliseconds(300 * tries))
                            do { next = try await again(at) } catch { problem = error }
                        }
                        guard let next else { return c.finish(throwing: Self.plain(problem)) }
                        bytes = next
                    }
                }
            }
            c.onTermination = { _ in t.cancel() }
        }
    }
    static let closed = "SolarWorks에서 이 대화가 끝났습니다. 다시 물으면 새 대화로 시작합니다."

    private func open(_ r: URLRequest) async throws -> URLSession.AsyncBytes {
        do {
            let (bytes, response) = try await Self.http.bytes(for: r)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else { throw Failure(message: "SolarWorks 서버 오류 (\(code))", code: code) }
            return bytes
        } catch { throw Self.plain(error) }
    }

    /// 답을 멈춘다. 맡겨 둔 하위 에이전트는 따로 멈춰야 한다.
    func interrupt(_ session: String, jobs: [String] = []) async {
        _ = try? await post(session, ["type": "user.interrupt"])
        for j in jobs { _ = try? await post(session, ["type": "user.job_stop", "job_id": j]) }
    }

    /// 승인이 필요한 도구 호출. 이미 답했으면 nil, 아직 위험 판정 전이면 risky가 nil.
    func pendingCall(_ event: String, session: String) async throws -> (name: String, input: [String: Any], id: String, risky: Bool?)? {
        let all = try await list("/v1/sessions/\(session)/events?types=agent.tool_use,agent.mcp_tool_use,user.tool_confirmation,span.tool_risk")
        guard let call = all.last(where: { $0["id"] as? String == event && $0["name"] != nil }) else { return nil }
        let id = call["type"] as? String == "agent.tool_use" ? call["tool_use_id"] as? String ?? event : event
        if all.contains(where: { $0["type"] as? String == "user.tool_confirmation" && $0["tool_use_id"] as? String == id }) { return nil }
        let risk = all.last { $0["type"] as? String == "span.tool_risk" && $0["event_id"] as? String == event }
        return (call["name"] as? String ?? "도구", call["input"] as? [String: Any] ?? [:], id, risk?["risky"] as? Bool)
    }

    func confirm(_ call: String, session: String, allow: Bool) {
        Task { try? await post(session, ["type": "user.tool_confirmation", "tool_use_id": call, "result": allow ? "allow" : "deny"]) }
    }

    /// 답변에서 만든 문서를 폴더에 내려받는다
    func download(artifact id: String, to folder: URL) async throws -> URL {
        guard Self.isID(id) else { throw Failure(message: "문서를 받지 못했습니다.") }
        let info = try await send("GET", "/v1/artifacts/\(id)")
        let (data, r) = try await Self.http.data(for: request("GET", "/v1/artifacts/\(id)/content"))
        guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw Failure(message: "문서를 받지 못했습니다.") }
        let name = String(((info["name"] as? String ?? "") as NSString).lastPathComponent.drop { $0 == "." })
        let at = folder.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: at, withIntermediateDirectories: true)
        let url = at.appendingPathComponent(name.isEmpty ? "artifact" : name)
        try data.write(to: url)
        return url
    }

    func cleanup() { try? FileManager.default.removeItem(at: dir) }

    // MARK: HTTP

    @discardableResult
    private func post(_ session: String, _ event: [String: Any]) async throws -> String {
        let r = try await send("POST", "/v1/sessions/\(session)/events", ["events": [event]])
        return (r["events"] as? [[String: Any]])?.first?["id"] as? String ?? ""
    }
    private func reuse(_ path: String, _ spec: [String: Any], where match: ([String: Any]) -> Bool) async throws -> String {
        if let id = try await list(path + "?limit=100").first(where: match)?["id"] as? String { return id }
        guard let id = try await send("POST", path, spec)["id"] as? String else { throw Failure(message: "SolarWorks를 준비하지 못했습니다.") }
        return id
    }
    private func list(_ path: String) async throws -> [[String: Any]] { try await send("GET", path)["data"] as? [[String: Any]] ?? [] }

    private func request(_ method: String, _ path: String, _ body: [String: Any]? = nil) throws -> URLRequest {
        guard let u = URL(string: base + path) else { throw Failure(message: "SolarWorks 서버 주소가 없습니다.") }
        var r = URLRequest(url: u)
        r.httpMethod = method
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return r
    }
    @discardableResult
    private func send(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> [String: Any] {
        var r = try request(method, path, body)
        r.timeoutInterval = 30
        let d: Data, response: URLResponse
        do { (d, response) = try await Self.http.data(for: r) } catch { throw Self.plain(error) }
        let o = (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:]
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw Failure(message: (o["error"] as? [String: Any])?["message"] as? String ?? "SolarWorks 서버 오류 (\(code))", code: code)
        }
        return o
    }

    /// 시스템 오류 대신 알아보기 쉬운 말로 바꾼다
    nonisolated private static func plain(_ e: Error) -> Error {
        guard let u = e as? URLError, u.code != .cancelled else { return e }
        return Failure(message: u.code == .timedOut ? "SolarWorks가 응답하지 않습니다. 다시 물으면 이어집니다." : "SolarWorks와 연결이 끊어졌습니다. 다시 물으면 이어집니다.", code: Failure.unreachable)
    }
}
