import Foundation

/// 화면에 그대로 보여 줄 수 있는 오류
struct Failure: LocalizedError {
    let message: String
    var code = 0
    static let signedOut = -32000, unreachable = -1
    var lost: Bool { code == Self.unreachable }          // 프로그램이나 서버에 닿지 못했다
    var errorDescription: String? { message }
}

/// 배경에서 도는 프로그램 하나. 줄 단위 JSON-RPC로 묻고 답한다(ACP).
@MainActor
final class Helper {
    /// 프로그램이 먼저 보낸 것. id가 있으면 답을 기다리는 요청이다.
    var received: (_ method: String, _ id: Any?, _ params: [String: Any]) -> Void = { _, _, _ in }
    /// stderr의 마지막 부분
    var printed: (String) -> Void = { _ in }
    private(set) var alive = true

    private let name: String, process = Process(), input = Pipe()
    private let writer = DispatchQueue(label: "com.hunkim.askall.helper.write")
    private var waiting: [Int: CheckedContinuation<[String: Any], Error>] = [:], nextID = 0
    private var buffer = Data(), errors = "", closing: Task<Void, Never>?

    #if STRESS
    var pid: pid_t { process.processIdentifier }
    static let patience = Double(ProcessInfo.processInfo.environment["STRESS_PATIENCE"] ?? "") ?? 1      // 테스트에서 기다리는 시간을 줄인다
    #else
    static let patience = 1.0
    #endif

    init(_ name: String, _ program: String, _ arguments: [String], env: [String: String], cwd: URL) throws {
        self.name = name
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments; process.environment = env; process.currentDirectoryURL = cwd
        let out = Pipe(), err = Pipe()
        process.standardInput = input; process.standardOutput = out; process.standardError = err
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil }
            DispatchQueue.main.async { MainActor.assumeIsolated { if !d.isEmpty { self?.read(d) } } }
            if d.isEmpty { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { MainActor.assumeIsolated { self?.ended() } } }      // 끝난 까닭이 나올 틈을 둔다
        }
        err.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self else { return }
                self.errors = String((self.errors + String(decoding: d, as: UTF8.self)).suffix(600))
                self.printed(self.errors)
            } }
        }
        // 이 프로그램이 실행한 다른 프로그램이 출력 통로를 쥐고 있어도 끝난 것을 안다
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated { self?.ended() } }
        }
        try process.run()
    }

    /// 묻고 답을 기다린다. within초 안에 답이 없으면 오류로 끝낸다.
    @discardableResult
    func call(_ method: String, _ params: [String: Any], within limit: Double? = nil) async throws -> [String: Any] {
        guard alive else { throw Failure(message: "\(name)와 연결이 끊어졌습니다.", code: Failure.unreachable) }
        nextID += 1
        let id = nextID
        let timer = limit.map { seconds in Task { [weak self, name] in
            try? await Task.sleep(for: .seconds(seconds * Self.patience))
            guard !Task.isCancelled else { return }
            self?.waiting.removeValue(forKey: id)?.resume(throwing: Failure(message: "\(name)가 \(Int(seconds))초 동안 응답하지 않습니다."))
        } }
        defer { timer?.cancel() }
        return try await withCheckedThrowingContinuation { waiting[id] = $0; send(["id": id, "method": method, "params": params]) }
    }

    /// 답을 기다리지 않고 보낸다. 받는 쪽이 느려도 화면이 멈추지 않게 배경에서 쓴다.
    func send(_ message: [String: Any]) {
        var m = message; m["jsonrpc"] = "2.0"
        guard alive, let d = try? JSONSerialization.data(withJSONObject: m) else { return }
        let to = input.fileHandleForWriting
        writer.async { try? to.write(contentsOf: d + Data([10])) }
    }

    private func read(_ d: Data) {
        buffer.append(d)
        guard d.contains(10) else { return }            // 긴 한 줄을 받는 중
        let lines = buffer.split(separator: 10, omittingEmptySubsequences: false)
        buffer = Data(lines.last ?? Data())
        for l in lines.dropLast() { if let o = try? JSONSerialization.jsonObject(with: Data(l)) as? [String: Any] { handle(o) } }
    }

    private func handle(_ m: [String: Any]) {
        if let method = m["method"] as? String { return received(method, m["id"], m["params"] as? [String: Any] ?? [:]) }
        guard let id = m["id"] as? Int, let c = waiting.removeValue(forKey: id) else { return }
        guard let e = m["error"] as? [String: Any] else { return c.resume(returning: m["result"] as? [String: Any] ?? [:]) }
        let more = e["data"] as? [String: Any]
        c.resume(throwing: Failure(message: e["data"] as? String ?? more?["message"] as? String ?? more?["details"] as? String ?? e["message"] as? String ?? "알 수 없는 오류",
                                   code: e["code"] as? Int ?? 0))
    }

    private func ended() {
        guard alive else { return }
        alive = false
        // 스스로 오류를 내고 끝났으면 마지막 줄이 까닭이다
        let failed = !process.isRunning && process.terminationReason == .exit && process.terminationStatus != 0
        let why = failed ? errors.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.last { !$0.isEmpty } : nil
        Log.app.error("\(self.name, privacy: .public)가 꺼짐: \(why ?? "", privacy: .private)")
        fail(Failure(message: "\(name)가 꺼졌습니다. 다시 물으면 새로 켭니다." + (why.map { "\n" + $0.prefix(200) } ?? "")))
    }

    private func fail(_ e: Error) { let all = waiting.values; waiting = [:]; all.forEach { $0.resume(throwing: e) } }

    /// 입력을 닫아 스스로 끝나게 한다. 그래야 실행하던 다른 프로그램도 정리한다. 끝나지 않으면 강제로 끝낸다.
    @discardableResult
    func close() -> Task<Void, Never> {
        if let closing { return closing }
        received = { _, _, _ in }; printed = { _ in }; alive = false
        fail(CancellationError())
        let to = input.fileHandleForWriting, p = process
        writer.async { try? to.close() }
        let t = Task {
            for (seconds, next) in [(1.5, SIGTERM), (0.5, SIGKILL), (0.5, 0)] {
                for _ in 0..<Int(seconds * 50) where p.isRunning { try? await Task.sleep(for: .milliseconds(20)) }
                if !p.isRunning { return }
                if next != 0 { kill(p.processIdentifier, next) }
            }
        }
        closing = t
        return t
    }
}
