import AppKit
import Security

/// 새 버전을 조용히 받아 두었다가 앱을 끌 때 바꾼다.
/// GitHub Releases의 AskAll.dmg 가운데 지금 앱과 같은 개발자가 서명하고, Apple이 확인했고, 더 새로운 것만 설치한다. 무엇을 받든 이 셋을 앱이 직접 확인한다.
@MainActor
final class Updater: ObservableObject {
    /// ready: 받아 두었다, manual: 새 버전이 있지만 이 자리에서는 스스로 바꿀 수 없다
    enum State: Equatable { case none, ready(String), manual(String) }
    @Published private(set) var state = State.none
    @Published var automatic = Settings.store.object(forKey: "autoUpdate") as? Bool ?? true {
        didSet { Settings.store.set(automatic, forKey: "autoUpdate"); if !automatic { discard(); state = .none } }
    }
    static let page = URL(string: "https://github.com/hunkim/askall/releases/latest")!

    private let app: URL, feed: URL, version: String
    private let talking: () -> Bool          // 화면에 대화가 있나
    private let web = URLSession(configuration: .ephemeral)
    private(set) var staged: URL?            // 확인을 마치고 기다리는 새 앱
    private var busy = false, asked = false, reopen = false
    private(set) var opening = false          // 받은 설치 파일을 열어 확인하는 중
    private var refused = ""                  // 받아 보니 쓸 수 없던 버전. 저절로는 다시 받지 않는다
    #if STRESS
    private(set) var problem = ""
    #endif

    init(app: URL = Bundle.main.bundleURL, feed: URL = URL(string: "https://api.github.com/repos/hunkim/askall/releases/latest")!, talking: @escaping () -> Bool) {
        self.app = app; self.feed = feed; self.talking = talking; version = Self.version(of: app)
    }

    /// 켜고 잠시 뒤에, 그다음부터 여섯 시간마다 본다
    func start() {
        Task {
            try? await Task.sleep(for: .seconds(8))
            while true { if automatic { await check() }; try? await Task.sleep(for: .seconds(6 * 3600)) }
        }
    }

    // MARK: 찾아서 받기

    /// byHand: 사용자가 메뉴에서 눌렀다. 결과를 창으로 알린다. 이미 찾는 중이었으면 그것이 끝날 때 알린다.
    func check(byHand: Bool = false) async {
        if byHand { asked = true }
        guard !busy else { return }
        busy = true; defer { busy = false; asked = false }
        #if STRESS
        problem = ""
        #endif
        do { try await fetch() } catch {
            Log.app.error("업데이트하지 못함: \(error.localizedDescription, privacy: .public)")
            #if STRESS
            problem = error.localizedDescription
            #endif
            if state == .none {
                if asked, await Self.tell("업데이트하지 못했습니다", error.localizedDescription, ["닫기", "내려받기 페이지 열기"]) == 1 { Browser.open(Self.page) }
                return
            }
        }
        guard asked else { return }
        if state == .none { await Self.tell("가장 새로운 버전입니다", "Ask All \(version)을 쓰고 있습니다.") } else { await act(ask: true) }
    }

    /// 더 새로운 것이 나왔으면 받아서 확인해 둔다
    private func fetch() async throws {
        let new = try await latest()
        var have = version
        if case .ready(let v) = state, let staged, Self.version(of: staged) == v { have = v }          // 며칠 두면 macOS가 임시 폴더를 비운다. 사라졌으면 다시 받는다
        guard Self.newer(new.version, than: have), asked || new.version != refused else { return }
        guard replaceable else { return state = .manual(new.version) }
        let file = try await download(new.dmg), app = app, fresh: URL
        opening = true; defer { opening = false }
        do { fresh = try await Task.detached(priority: .utility) { defer { try? FileManager.default.removeItem(at: file) }; return try Self.unpack(file, over: app) }.value } catch { refused = new.version; throw error }
        guard automatic || asked else { return Self.remove(fresh) }          // 받는 사이에 자동 업데이트를 껐다
        discard(); staged = fresh; state = .ready(Self.version(of: fresh))
        Log.app.info("새 버전 \(new.version, privacy: .public)을 받아 둠")
    }

    private struct Release: Decodable {
        struct Asset: Decodable { let name: String, browser_download_url: URL }
        let tag_name: String, assets: [Asset]
    }
    private func latest() async throws -> (version: String, dmg: URL) {
        var q = URLRequest(url: feed, timeoutInterval: 20); q.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (d, r) = try await web.data(for: q)
        guard (r as? HTTPURLResponse)?.statusCode == 200, let it = try? JSONDecoder().decode(Release.self, from: d) else { throw Failure(message: "GitHub에서 새 버전을 확인하지 못했습니다. 잠시 뒤에 다시 해 주세요.") }
        guard let a = it.assets.first(where: { $0.name == "AskAll.dmg" }) else { throw Failure(message: "새 버전에 설치 파일이 없습니다.") }
        return (String(it.tag_name.drop { $0 == "v" }), a.browser_download_url)
    }
    private func download(_ u: URL) async throws -> URL {
        let (file, r) = try await web.download(from: u)
        guard (r as? HTTPURLResponse)?.statusCode == 200 else { try? FileManager.default.removeItem(at: file); throw Failure(message: "설치 파일을 내려받지 못했습니다.") }
        return file
    }

    /// 앱이 놓인 자리를 바꿀 수 있나. 설치하지 않고 dmg에서 바로 열었거나, 직접 만들어 서명한 사람을 알 수 없는 앱이면 바꾸지 않는다.
    private var replaceable: Bool {
        !app.path.contains("/AppTranslocation/") && [app, app.deletingLastPathComponent()].allSatisfy { FileManager.default.isWritableFile(atPath: $0.path) } && (try? Self.signer(of: app)) != nil
    }

    // MARK: 바꾸기

    /// 받아 둔 버전으로 바꾸고 다시 연다. 화면의 대화가 닫히므로 대화가 있으면 먼저 묻는다. ask면 대화가 없어도 묻는다.
    func act(ask: Bool = false) async {
        switch state {
        case .none: return
        case .manual(let v):
            if ask, await Self.tell("새 버전 \(v)이 나왔습니다", "지금 자리에서는 저절로 바꿀 수 없습니다. 내려받아 응용 프로그램 폴더에 넣어 주세요.", ["내려받기 페이지 열기", "나중에"]) != 0 { return }
            Browser.open(Self.page)
        case .ready(let v):
            let talk = talking()
            if ask || talk, await Self.tell("\(v) 버전으로 바꾸고 다시 시작할까요?", (talk ? "지금 화면의 대화는 닫힙니다. " : "") + "나중에 하면 앱을 끌 때 저절로 바뀝니다.", ["다시 시작", "나중에"]) != 0 { return }
            reopen = true; Quit.now()
        }
    }

    /// 앱이 끝나기 직전에 부른다. 받아 둔 것이 있으면 통째로 바꾼다. 설치 파일을 열어 보던 중이면 닫을 때까지 기다린다. 그냥 끝내면 열린 채로 남는다.
    func finish() async {
        for _ in 0..<50 where opening { try? await Task.sleep(for: .milliseconds(100)) }
        if let staged {
            do { try Self.swap(app, with: staged); Log.app.info("새 버전으로 바꿈") } catch { Log.app.error("새 버전으로 바꾸지 못함: \(error.localizedDescription, privacy: .public)") }
        }
        discard()
        guard reopen else { return }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh")          // 이 앱이 다 끝난 뒤에 연다
        p.arguments = ["-c", "while kill -0 \"$0\" 2>/dev/null; do sleep 0.1; done; exec /usr/bin/open \"$1\"", "\(getpid())", app.path]
        try? p.run()
    }

    private func discard() { staged.map(Self.remove); staged = nil }
    private static func remove(_ new: URL) { try? FileManager.default.removeItem(at: new.deletingLastPathComponent()) }

    /// 기다리는 동안 새 앱이 바뀌지 않았는지, 그사이 사용자가 더 새로운 것을 넣지 않았는지 다시 보고 바꾼다
    nonisolated static func swap(_ app: URL, with new: URL) throws {
        try verify(new, by: signer(of: app).same)
        guard newer(version(of: new), than: version(of: app)) else { return }
        _ = try FileManager.default.replaceItemAt(app, withItemAt: new, options: .usingNewMetadataOnly)
    }

    // MARK: 확인

    /// dmg를 풀어 새 앱을 꺼내고 믿을 수 있는지 확인한다. 같은 디스크에 두어야 한 번에 바꿀 수 있다.
    nonisolated static func unpack(_ dmg: URL, over app: URL) throws -> URL {
        let signer = try signer(of: app), fm = FileManager.default
        try verify(dmg, by: signer.maker)          // 서명한 사람이 다르면 풀어 보지도 않는다
        let room = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true), disk = room.appendingPathComponent("disk"), new = room.appendingPathComponent("Ask All.app")
        do {
            try fm.createDirectory(at: disk, withIntermediateDirectories: false)
            guard run("/usr/bin/hdiutil", ["attach", "-quiet", "-nobrowse", "-noautoopen", "-readonly", "-mountpoint", disk.path, dmg.path]) else { throw Failure(message: "설치 파일을 열지 못했습니다.") }
            var volume = statfs(); statfs(disk.path, &volume)          // 폴더에서만 내려가고 장치가 남을 수 있어 장치 이름으로 닫는다
            let device = withUnsafeBytes(of: &volume.f_mntfromname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            defer { if !run("/usr/bin/hdiutil", ["detach", "-quiet", device]) { run("/usr/bin/hdiutil", ["detach", "-quiet", "-force", device]) } }
            try fm.copyItem(at: disk.appendingPathComponent("Ask All.app"), to: new)
            try verify(new, by: signer.same)
            guard assessed(new) else { throw Failure(message: "Apple이 확인하지 않은 파일입니다.") }
            guard newer(version(of: new), than: version(of: app)) else { throw Failure(message: "설치 파일에 든 앱이 지금 것보다 새롭지 않습니다.") }
            let need = (info(new)["LSMinimumSystemVersion"] as? String ?? "0").split(separator: ".").compactMap { Int($0) }, v = ProcessInfo.processInfo.operatingSystemVersion
            guard ![v.majorVersion, v.minorVersion].lexicographicallyPrecedes(need) else { throw Failure(message: "새 버전은 macOS \(need.map(String.init).joined(separator: "."))부터 쓸 수 있습니다.") }
            return new
        } catch { try? fm.removeItem(at: room); throw error }
    }

    /// 앱에 서명한 개발자. same: 그 개발자가 서명한 이 앱, maker: 그 개발자가 서명한 무엇이든. 개발자 인증서로 서명하지 않은 앱이면 실패한다.
    nonisolated static func signer(of app: URL) throws -> (same: SecRequirement, maker: SecRequirement) {
        var code: SecStaticCode?, info: CFDictionary?, same: SecRequirement?, maker: SecRequirement?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let d = info as? [String: Any], let team = d[kSecCodeInfoTeamIdentifier as String] as? String, let id = d[kSecCodeInfoIdentifier as String] as? String,
              [team, id].allSatisfy({ $0.range(of: "^[A-Za-z0-9.-]+$", options: .regularExpression) != nil }) else { throw Failure(message: "직접 만든 앱은 저절로 바꾸지 않습니다.") }
        // Apple이 발급한 Developer ID 인증서이고 팀이 같다
        let who = "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"\(team)\""
        guard SecRequirementCreateWithString(who as CFString, [], &maker) == errSecSuccess, SecRequirementCreateWithString("identifier \"\(id)\" and \(who)" as CFString, [], &same) == errSecSuccess, let same, let maker else { throw Failure(message: "서명을 읽지 못했습니다.") }
        try verify(app, by: same)
        return (same, maker)
    }

    /// 서명한 뒤에 한 글자라도 바뀌었거나 서명한 사람이 다르면 실패한다
    nonisolated static func verify(_ file: URL, by r: SecRequirement) throws {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(file as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate), r) == errSecSuccess else { throw Failure(message: "서명이 맞지 않는 파일이라 설치하지 않았습니다.") }
    }

    /// 처음 여는 앱을 볼 때처럼 macOS에 묻는다. Apple의 공증을 받지 않았거나 인증서가 취소되었으면 거절한다.
    nonisolated static func assessed(_ app: URL) -> Bool {
        #if STRESS
        if ProcessInfo.processInfo.environment["STRESS_UNNOTARIZED"] != nil { return true }
        #endif
        return run("/usr/sbin/spctl", ["-a", "-t", "exec", app.path])
    }

    nonisolated static func info(_ app: URL) -> [String: Any] { NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any] ?? [:] }
    nonisolated static func version(of app: URL) -> String { info(app)["CFBundleShortVersionString"] as? String ?? "" }
    /// 1.10.0은 1.9.9보다 새롭다. 숫자와 점이 아니면 새로운 것으로 보지 않는다.
    nonisolated static func newer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int]? { let p = s.components(separatedBy: ".").map { Int($0) }; return p.contains(nil) || p.count > 4 ? nil : (p.map { $0! } + [0, 0, 0]).prefix(4).map { $0 } }
        guard let a = parts(a) else { return false }
        return (parts(b) ?? [0]).lexicographicallyPrecedes(a)
    }

    @discardableResult
    nonisolated private static func run(_ program: String, _ arguments: [String]) -> Bool {
        let p = Process(); p.executableURL = URL(fileURLWithPath: program); p.arguments = arguments
        p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        p.waitUntilExit(); return p.terminationStatus == 0
    }

    /// 창을 띄우고 몇 번째 단추를 눌렀는지 알려 준다. Task 안에서 창을 띄우면 닫을 때까지 메인 큐가 멈춰 받던 답도 멈춘다. 그래서 실행 고리에서 띄운다.
    @discardableResult
    private static func tell(_ title: String, _ text: String, _ buttons: [String] = ["확인"]) async -> Int {
        #if STRESS
        return 0
        #else
        await withCheckedContinuation { c in
            RunLoop.main.perform { MainActor.assumeIsolated {
                let a = NSAlert(); a.messageText = title; a.informativeText = text; buttons.forEach { a.addButton(withTitle: $0) }
                NSApplication.shared.activate(ignoringOtherApps: true)
                c.resume(returning: a.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue)
            } }
        }
        #endif
    }
}
