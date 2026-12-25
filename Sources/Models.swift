import Foundation
import SQLite3

/// 원래 프로그램에서 지금 골라 둔 모델을 읽는다. 읽기만 하고 바꾸지 않는다.
enum ModelChoice {
    /// 이름표에 쓰는 짧은 이름. "nous:upstage/solar-mini-4-5:free" → "Solar Mini 4.5"
    static func name(_ id: String) -> String {
        let last = id.components(separatedBy: "/").last ?? id
        let base = last.components(separatedBy: ":").first { !$0.isEmpty } ?? last
        var words: [String] = []
        for w in base.split(whereSeparator: { "-_ ".contains($0) }).map(String.init) {
            if w.count <= 2, Int(w) != nil, let p = words.last, p.allSatisfy({ $0.isNumber || $0 == "." }) { words[words.count - 1] = p + "." + w }   // 4-5 → 4.5
            else { words.append(["gpt", "glm"].contains(w.lowercased()) ? w.uppercased() : w.prefix(1).uppercased() + w.dropFirst()) }
        }
        return words.joined(separator: " ").replacingOccurrences(of: #"(?<=[A-Za-z]{3})(?=\d)"#, with: " ", options: .regularExpression)       // Pro4 → Pro 4
    }

    // MARK: SolarWorks

    private static let solarDir = NSHomeDirectory() + "/Library/Application Support/Solar Work"

    /// SolarWorks 앱은 마지막으로 고른 모델(localStorage의 solar.lastModel)로 새 대화를 시작한다. 추론 강도는 앱의 최근 대화를 따른다.
    static func solar() -> (id: String, effort: String?)? {
        let recent = recentSessions()
        guard let id = lastPicked() ?? recent.first?.model else { return nil }
        return (id, recent.first { $0.model == id }?.effort)
    }

    /// 최근에 바뀐 값은 LevelDB 로그에 압축되지 않은 채 있다: 키, 길이(1바이트), 0x01(Latin-1), 값
    private static func lastPicked() -> String? {
        let dir = URL(fileURLWithPath: solarDir + "/Local Storage/leveldb"), key = Data("solar.lastModel".utf8)
        let logs = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "log" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
        for log in logs {
            guard let d = try? Data(contentsOf: log) else { continue }
            var end = d.endIndex
            while let r = d.range(of: key, options: .backwards, in: d.startIndex..<end) {
                end = r.lowerBound
                let at = r.upperBound                        // 프로젝트별 키(solar.lastModel:…)는 여기서 걸러진다
                guard at + 1 < d.endIndex, d[at + 1] == 1, d[at] > 1, d[at] < 128, at + 1 + Int(d[at]) <= d.endIndex else { continue }
                let v = String(decoding: d[(at + 2)..<(at + 1 + Int(d[at]))], as: UTF8.self)
                if v.range(of: #"^[\w.:/\-]+$"#, options: .regularExpression) != nil { return v }
            }
        }
        return nil
    }

    private static func recentSessions() -> [(model: String, effort: String?)] {
        var db: OpaquePointer?, q: OpaquePointer?
        defer { sqlite3_finalize(q); sqlite3_close(db) }
        guard sqlite3_open_v2(solarDir + "/solar.db", &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              sqlite3_prepare_v2(db, "select agent_model, agent_model_effort from sessions where origin = 'user' and parent_session_id is null order by created_at desc limit 100", -1, &q, nil) == SQLITE_OK
        else { return [] }
        var out: [(String, String?)] = []
        while sqlite3_step(q) == SQLITE_ROW {
            guard let m = sqlite3_column_text(q, 0) else { continue }
            out.append((String(cString: m), sqlite3_column_text(q, 1).map { String(cString: $0) }))
        }
        return out
    }

    // MARK: Freebuff

    /// freebuff에서 마지막으로 고른 모델
    static func freebuff() -> String? {
        guard let d = FileManager.default.contents(atPath: NSHomeDirectory() + "/.config/manicode/settings.json") else { return nil }
        return (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["freebuffModel"] as? String
    }

    // MARK: Hermes

    /// ~/.hermes/config.yaml의 model.default. 대화를 시작하면 Hermes가 알려 준 값으로 바뀐다.
    static func hermes() -> String? {
        guard let text = try? String(contentsOfFile: NSHomeDirectory() + "/.hermes/config.yaml", encoding: .utf8) else { return nil }
        var inside = false
        for line in text.components(separatedBy: "\n") {
            if !line.hasPrefix(" ") { inside = line.hasPrefix("model:"); continue }
            let t = line.trimmingCharacters(in: .whitespaces)
            if inside, t.hasPrefix("default:") { return t.dropFirst(8).trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) }
        }
        return nil
    }
}
