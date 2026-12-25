import AppKit
import os

/// 문제가 생겼을 때 살펴볼 기록. 질문과 답은 남기지 않는다.
///   log show --last 1h --info --predicate 'subsystem == "com.hunkim.askall"'
enum Log {
    static let app = Logger(subsystem: "com.hunkim.askall", category: "app")
    static let solar = Logger(subsystem: "com.hunkim.askall", category: "solarworks")
    static let hermes = Logger(subsystem: "com.hunkim.askall", category: "hermes")
    static let daum = Logger(subsystem: "com.hunkim.askall", category: "daum")
    static let freebuff = Logger(subsystem: "com.hunkim.askall", category: "freebuff")
}

/// 앱을 끝낸다. 실행 고리에서 부른다. Task나 메인 큐 안에서 바로 부르면 끝날 때까지 메인 큐가 멈춰서, 끄는 일을 기다리다 영영 끝나지 않는다.
@MainActor
enum Quit { static var now: () -> Void = { RunLoop.main.perform { MainActor.assumeIsolated { NSApplication.shared.terminate(nil) } } } }

/// 앱이 기억하는 설정
enum Settings {
    #if STRESS
    /// 시험하는 동안에는 메모리에만 둔다. 사용자의 설정 폴더에 남거나 나란히 도는 다른 시험과 섞이지 않는다.
    final class Memory: UserDefaults {
        private var kept: [String: Any] = [:]
        override func object(forKey k: String) -> Any? { kept[k] }
        override func set(_ v: Any?, forKey k: String) { kept[k] = v }
        override func set(_ v: Bool, forKey k: String) { kept[k] = v }
        override func bool(forKey k: String) -> Bool { kept[k] as? Bool ?? false }
        override func string(forKey k: String) -> String? { kept[k] as? String }
    }
    static let store: UserDefaults = Memory()
    #else
    static let store = UserDefaults.standard
    #endif
}

/// 앱에 든 파일 (Resources 폴더)
enum Assets {
    static let folder: URL? = {
        #if STRESS
        if let d = ProcessInfo.processInfo.environment["STRESS_RESOURCES"] { return URL(fileURLWithPath: d) }
        #endif
        return Bundle.main.resourceURL
    }()
    static func text(_ name: String) -> String { folder.flatMap { try? String(contentsOf: $0.appendingPathComponent(name), encoding: .utf8) } ?? "" }
}

/// 화면 속 링크를 기본 브라우저로 연다
@MainActor
enum Browser {
    #if STRESS
    static var opened: [String] = []             // 테스트에서는 브라우저를 띄우지 않고 기록만 한다
    #endif
    /// 웹과 메일 주소만 연다. 다른 앱을 실행하는 주소는 열지 않는다.
    static func open(_ u: URL) {
        guard ["http", "https", "mailto"].contains(u.scheme?.lowercased() ?? "") else { return }
        #if STRESS
        opened.append(u.absoluteString)
        #else
        NSWorkspace.shared.open(u)
        #endif
    }
}

/// 사람이 터미널에서 실행할 명령을 건넨다. 앱이 대신 실행하지 않는다.
@MainActor
enum Handoff {
    #if STRESS
    static var copied = "", terminals = 0        // 테스트에서는 쓰는 사람의 클립보드와 화면을 건드리지 않고 기록만 한다
    #endif
    static func copy(_ command: String) {
        #if STRESS
        copied = command
        #else
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(command, forType: .string)
        #endif
    }
    /// 터미널은 새 창으로 연다. 열려 있던 창에서는 다른 프로그램이 돌고 있을 수 있다.
    static func toTerminal(_ command: String) {
        copy(command)
        #if STRESS
        terminals += 1
        #else
        NSWorkspace.shared.open([URL(fileURLWithPath: NSHomeDirectory())], withApplicationAt: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"), configuration: NSWorkspace.OpenConfiguration())
        #endif
    }
}

/// 터미널에서 칠 때와 같은 환경 변수. 앱을 Finder에서 열면 PATH에 기본 폴더만 들어 있어 설치한 프로그램과 도구를 찾지 못한다.
@MainActor
enum LoginShell {
    private static var task: Task<[String: String], Never>?, reading = false
    #if STRESS
    static var reads = 0
    #endif

    /// 한 번 읽어 두고 쓴다. again이면 다시 읽는다(그사이 프로그램을 설치했을 때). 읽는 중에 또 부르면 그것을 함께 기다린다.
    static func environment(again: Bool = false) async -> [String: String] {
        if task == nil || again && !reading {
            reading = true
            #if STRESS
            reads += 1
            #endif
            task = Task { let env = await Task.detached(priority: .userInitiated) { read() }.value; reading = false; return env }
        }
        return await task!.value
    }

    /// PATH에 있는 프로그램의 위치
    static func find(_ name: String, in env: [String: String]) -> String? {
        (env["PATH"] ?? "").components(separatedBy: ":").map { $0 + "/" + name }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// 터미널에 그대로 붙여 넣을 수 있게 적은 프로그램. 앱이 찾아보는 폴더가 사용자의 PATH에는 없을 수 있어 이름만 적지 않는다.
    static func typed(_ path: String) -> String {
        let home = NSHomeDirectory() + "/", short = path.hasPrefix(home) ? "~/" + path.dropFirst(home.count) : path
        return short.range(of: "^[A-Za-z0-9~/._-]+$", options: .regularExpression) != nil ? short : SolarServer.quoted(path)
    }

    /// 로그인 셸에 물어본다. 셸 설정이 화면에 무언가를 묻지 못하게 터미널 없이 실행하고, 8초 안에 답이 없으면 기본값을 쓴다.
    nonisolated private static func read() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        // 환경 변수 SHELL은 앱을 켜는 쪽이 아무 프로그램으로나 바꿀 수 있어, 이 계정에 정해진 셸을 쓴다
        let shell = getpwuid(getuid()).map { String(cString: $0.pointee.pw_shell) } ?? "/bin/zsh", p = Process(), out = Pipe(), mark = "@@askall@@"
        p.executableURL = URL(fileURLWithPath: ["zsh", "bash"].contains((shell as NSString).lastPathComponent) ? shell : "/bin/zsh")
        p.arguments = ["-lic", "printf '\\0\(mark)\\0'; /usr/bin/env -0; printf '\(mark)\\0'"]
        p.standardInput = FileHandle.nullDevice; p.standardOutput = out; p.standardError = FileHandle.nullDevice
        var text = Data(), found: [String: String] = [:]
        if (try? p.run()) != nil {
            let fd = out.fileHandleForReading.fileDescriptor, end = Date().addingTimeInterval(8)
            var b = [UInt8](repeating: 0, count: 65536)
            while found.isEmpty, Date() < end {
                var wait = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                if poll(&wait, 1, 250) <= 0 { continue }
                let n = Darwin.read(fd, &b, b.count)
                if n <= 0 { break }
                text.append(contentsOf: b[0..<n])
                let parts = text.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
                guard let a = parts.firstIndex(of: mark), let z = parts.lastIndex(of: mark), z > a else { continue }
                for line in parts[(a + 1)..<z] { if let eq = line.firstIndex(of: "=") { found[String(line[..<eq])] = String(line[line.index(after: eq)...]) } }
            }
            if found.isEmpty, p.isRunning { kill(p.processIdentifier, SIGKILL) }        // 대화형 셸은 SIGTERM을 무시한다
        }
        if found.isEmpty { Log.app.error("셸 환경을 읽지 못해 기본값을 씀") }
        for k in ["_", "SHLVL", "PWD", "OLDPWD", "TERM"] { found[k] = nil }
        env.merge(found) { $1 }
        // 설정에서 빠져 있어도 흔히 설치되는 곳은 찾아본다
        let path = (found["PATH"] ?? env["PATH"] ?? "").components(separatedBy: ":")
        let usual = [NSHomeDirectory() + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        env["PATH"] = (path + usual.filter { !path.contains($0) }).filter { !$0.isEmpty }.joined(separator: ":")
        return env
    }
}
