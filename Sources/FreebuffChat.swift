import Foundation

/// freebuff가 저장하는 대화를 읽는다. 답을 다른 칸과 같은 모양으로 보이기 위해서다. 읽기만 하고 고치지 않는다.
///   ~/.config/manicode/projects/<작업 폴더 이름>/chats/<시작한 때>/chat-messages.json
/// freebuff는 질문을 받았을 때, 도구를 쓸 때마다, 답이 끝났을 때 이 파일을 새로 쓴다.
enum FreebuffChat {
    struct Next: Equatable { let label: String, prompt: String }
    struct Talk: Equatable {
        var turns: [AgentEngine.Turn] = []
        var next: [Next] = []               // 마지막 답이 권하는 다음 질문
        var done = true                     // 마지막 답까지 다 적혀 있다
    }

    private static let folder: URL = {
        var home = NSHomeDirectory() + "/.config/manicode"
        #if STRESS
        home = ProcessInfo.processInfo.environment["STRESS_MANICODE"] ?? home          // 시험에서는 쓰고 있는 대화를 읽지 않는다
        #endif
        return URL(fileURLWithPath: home + "/projects/\(WorkDir.of(.freebuff).lastPathComponent)/chats")
    }()

    static func changed(_ u: URL) -> Date? { (try? FileManager.default.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date }

    /// 방금 물은 질문이 적힌 대화. 이름이 같은 다른 폴더에서 쓰는 freebuff의 대화를 가져오지 않게 마지막 질문을 견준다. 질문을 모르면 가장 최근 것이다.
    /// after: 앞 질문의 id. 같은 질문을 또 했을 때 앞의 답을 새 답으로 알지 않는다.
    static func find(_ question: String?, after: String?, since: Date) -> URL? {
        let all = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).map { $0.appendingPathComponent("chat-messages.json") }
        let fresh = all.compactMap { u in changed(u).map { (u, $0) } }.filter { $0.1 >= since }.sorted { $0.1 > $1.1 }.map(\.0)
        guard let question else { return fresh.first }
        return fresh.first { u in read(u)?.turns.last.map { $0.id != after && squeeze($0.question) == squeeze(question) } == true }
    }

    /// 빈칸과 터미널의 테두리를 뺀 글. 줄이 바뀌거나 빈칸이 달라져도 같은 글인지 알 수 있다.
    static func squeeze(_ s: String) -> String { s.filter { !$0.isWhitespace && !"│┃|▍".contains($0) } }

    static func read(_ u: URL) -> Talk? { FileManager.default.contents(atPath: u.path).flatMap(parse) }

    /// 쓰는 중인 파일이면 nil. 다음에 다시 읽는다.
    static func parse(_ data: Data) -> Talk? {
        guard let all = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return nil }
        var talk = Talk()
        for m in all {
            let text = m["content"] as? String ?? "", blocks = m["blocks"] as? [[String: Any]] ?? []
            if m["variant"] as? String == "user" {
                if !talk.done, let i = talk.turns.indices.last, talk.turns[i].status.isEmpty { talk.turns[i].status = unfinished }          // 답하는 중에 꺼졌거나, 터미널에서 말을 보탰다
                let long = (m["textAttachments"] as? [[String: Any]] ?? []).compactMap { $0["content"] as? String }          // 2,000자가 넘는 질문
                let (asked, paths) = Attach.split((long + [text]).filter { !$0.isEmpty }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
                talk.turns.append(.init(id: m["id"] as? String ?? "\(talk.turns.count)", question: Freebuff.asAsked(asked), given: paths.map { WorkDir.of(.freebuff).appendingPathComponent($0) }))
                talk.next = []; talk.done = false
                continue
            }
            guard var t = talk.turns.popLast() else { continue }         // 질문보다 먼저 나온 안내
            if ["sys-", "divider"].contains(where: (m["id"] as? String ?? "").hasPrefix) {          // 답이 아니라 freebuff의 안내. 광고는 화면에 뜬 것을 읽어 보인다
                if !text.isEmpty { t.status = text }
                talk.turns.append(t); continue
            }
            defer { talk.turns.append(t) }
            if m["variant"] as? String == "error" { t.status = text; t.failed = true; talk.done = true; continue }
            talk.done = m["isComplete"] as? Bool == true
            var said: [String] = []
            let from = t.tools.count
            func walk(_ blocks: [[String: Any]], inner: Bool) {
                for b in blocks {
                    switch b["type"] as? String {
                    case "text": if !inner, b["textType"] as? String != "reasoning" { said.append(b["content"] as? String ?? "") }          // reasoning: 혼잣말
                    case "tool":
                        let name = b["toolName"] as? String ?? "도구", input = b["input"] as? [String: Any] ?? [:]
                        if name == "suggest_followups" {
                            talk.next = (input["followups"] as? [[String: Any]] ?? []).compactMap { f in (f["prompt"] as? String).map { Next(label: f["label"] as? String ?? $0, prompt: $0) } }
                        } else if !quiet.contains(name) {
                            t.tools.append(.init(id: b["toolCallId"] as? String ?? "\(t.tools.count)", name: name, input: input, status: b["output"] == nil ? "in_progress" : "completed"))
                        }
                    case "agent":
                        t.tools.append(.init(id: b["agentId"] as? String ?? "\(t.tools.count)", name: "agent", input: ["name": b["agentName"] as? String ?? ""], status: b["status"] as? String == "running" ? "in_progress" : "completed"))
                        walk(b["blocks"] as? [[String: Any]] ?? [], inner: true)
                    case "ask-user":
                        t.tools.append(.init(id: b["toolCallId"] as? String ?? "\(t.tools.count)", name: "ask_user", input: ["text": (b["questions"] as? [[String: Any]])?.first?["question"] as? String ?? ""], status: "completed"))
                    default: break
                    }
                }
            }
            walk(blocks, inner: false)
            var answer = (said.isEmpty ? [text] : said).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
            if answer.hasSuffix(cut) {
                answer = String(answer.dropLast(cut.count)).trimmingCharacters(in: .whitespacesAndNewlines); t.status = stopped
            }
            if talk.done { for i in from..<t.tools.count where t.tools[i].status == "in_progress" { t.tools[i].status = t.status.isEmpty ? "completed" : "failed" } }
            if let e = m["userError"] as? String, !e.isEmpty { t.status = e; t.failed = true }
            t.answer = [t.answer, answer].filter { !$0.isEmpty }.joined(separator: "\n\n")
        }
        return talk
    }
    static let unfinished = "답이 끝나지 않았습니다", stopped = "중지됨"
    private static let cut = "[response interrupted]"
    /// 답을 끝내거나 정리할 때 쓰는 도구. 한 일이 아니므로 목록에 넣지 않는다.
    private static let quiet: Set<String> = ["end_turn", "task_completed", "set_output", "set_messages", "add_message"]
}
