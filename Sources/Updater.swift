import AppKit
import Security

/// 새 버전을 받아 두고 화면에 알린다. 누르면 바로, 두면 앱을 끌 때 바꾼다. 화면은 Update.swift가 그린다.
/// GitHub Releases의 AskAll.dmg 가운데 지금 앱과 같은 개발자가 서명하고, Apple이 확인했고, 더 새로운 것만 설치한다. 무엇을 받든 이 셋을 앱이 직접 확인한다.
@MainActor
final class Updater: ObservableObject {
    /// loading: 받는 중, ready: 받아 두었다, manual: 새 버전이 있지만 이 자리에서는 스스로 바꿀 수 없다
    enum State: Equatable { case none, loading(String), ready(String), manual(String) }
    /// 창 위에 뜨는 업데이트 화면. 저절로 뜨는 것은 사용자가 시킨 업데이트의 결과뿐이다.
    enum Card: Equatable { case looking, latest, offer, working, failed(String), done }
    enum Step: Int, CaseIterable { case download, prove, close, swap, open }
    struct News: Equatable { var version = "", text = "", size: Int64 = 0 }

    @Published private(set) var state = State.none
    @Published private(set) var card: Card?
    @Published private(set) var step = Step.download
    @Published private(set) var got = 0.0               // 받은 비율
    @Published private(set) var news = News()            // 새 버전에서 달라진 점
    @Published private(set) var arrived: News?           // 방금 이 버전으로 바뀌었다
    @Published var automatic = Settings.store.object(forKey: "autoUpdate") as? Bool ?? true {
        didSet { Settings.store.set(automatic, forKey: "autoUpdate"); if !automatic { discard(); state = .none } }
    }
    static let page = URL(string: "https://github.com/hunkim/askall/releases/latest")!

    private let app: URL, feed: URL
    let version: String, talking: () -> Bool          // talking: 화면에 대화가 있나
    private let web = URLSession(configuration: .ephemeral)
    private(set) var staged: URL?            // 확인을 마치고 기다리는 새 앱
    private var busy = false, asked = false
    private var wanted = false                // 받는 대로 바꾸라고 했다
    private(set) var installing = false       // 화면에 보이면서 바꾸는 중. 끝나면 다시 연다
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
        greet()
        Task {
            try? await Task.sleep(for: .seconds(8))
            while true { if automatic { await check() }; try? await Task.sleep(for: .seconds(6 * 3600)) }
        }
    }

    // MARK: 찾아서 받기

    /// byHand: 사용자가 메뉴에서 눌렀다. 찾는 것부터 결과까지 화면에 보인다. 이미 찾는 중이었으면 그것을 이어서 보인다.
    func check(byHand: Bool = false) async {
        if byHand { asked = true; if card != .working { if case .loading = state { card = .offer } else { card = .looking } } }
        guard !busy else { return }
        busy = true; defer { busy = false; asked = false; wanted = false }
        #if STRESS
        problem = ""
        #endif
        let had = news
        do {
            var hand: Bool
            repeat { hand = asked; try await fetch() } while asked != hand          // 저절로 찾는 사이에 눌렀으면, 저절로는 건너뛴 것도 다시 본다
        } catch {
            Log.app.error("업데이트하지 못함: \(error.localizedDescription, privacy: .public)")
            #if STRESS
            problem = error.localizedDescription
            #endif
            news = had; state = staged.map { .ready(Self.version(of: $0)) } ?? .none          // 먼저 받아 둔 것이 있으면 그것은 그대로 쓸 수 있다
            if [.looking, .offer, .working].contains(card) { card = card == .looking && staged != nil ? .offer : .failed(error.localizedDescription) }
            return
        }
        if card == .looking { card = state == .none ? .latest : .offer }
        if card == .working { if case .ready = state, wanted { begin() } else { card = state == .none ? nil : .offer } }
    }

    /// 더 새로운 것이 나왔으면 받아서 확인해 둔다
    private func fetch() async throws {
        let new = try await latest(), v = new.news.version
        var have = version
        if case .ready(let v) = state, let staged, Self.version(of: staged) == v { have = v }          // 며칠 두면 macOS가 임시 폴더를 비운다. 사라졌으면 다시 받는다
        guard Self.newer(v, than: have), asked || v != refused else { return }
        news = new.news
        guard replaceable else { return state = .manual(v) }
        got = 0; step = .download; state = .loading(v); if card == .looking { card = .offer }
        let file = try await download(new.dmg), app = app, fresh: URL
        opening = true; step = .prove; defer { opening = false }
        do { fresh = try await Task.detached(priority: .utility) { defer { try? FileManager.default.removeItem(at: file) }; return try Self.unpack(file, over: app) }.value } catch { refused = v; throw error }
        guard automatic || asked else { state = .none; return Self.remove(fresh) }          // 받는 사이에 자동 업데이트를 껐다
        discard(); staged = fresh; state = .ready(Self.version(of: fresh))
        Log.app.info("새 버전 \(v, privacy: .public)을 받아 둠")
    }

    private struct Release: Decodable {
        struct Asset: Decodable { let name: String, browser_download_url: URL, size: Int64? }
        let tag_name: String, body: String?, assets: [Asset]
    }
    private func latest() async throws -> (news: News, dmg: URL) {
        var q = URLRequest(url: feed, timeoutInterval: 20); q.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (d, r) = try await web.data(for: q)
        guard (r as? HTTPURLResponse)?.statusCode == 200, let it = try? JSONDecoder().decode(Release.self, from: d) else { throw Failure(message: "GitHub에서 새 버전을 확인하지 못했습니다. 잠시 뒤에 다시 해 주세요.") }
        guard let a = it.assets.first(where: { $0.name == "AskAll.dmg" }) else { throw Failure(message: "새 버전에 설치 파일이 없습니다.") }
        return (News(version: String(it.tag_name.drop { $0 == "v" }), text: Self.digest(it.body ?? ""), size: a.size ?? 0), a.browser_download_url)
    }
    /// 배포 글에서 앱에 보일 부분. 설치 방법과 SHA-256은 앱에서 볼 일이 없으므로 <!-- 앱에는 여기까지 -->나 SHA-256이 나오는 줄에서 자른다.
    nonisolated static func digest(_ body: String) -> String {
        let lines = body.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        return String(lines.prefix { !$0.hasPrefix("<!--") && !$0.contains("SHA-256") }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines).prefix(6000))
    }
    private func download(_ u: URL) async throws -> URL {
        let meter = Meter { [weak self] n, all in
            guard let self, case .loading = state, !opening else { return }
            let size = news.size > 0 ? news.size : all; if size > 0 { got = max(got, min(1, Double(n) / Double(size))) }
        }
        let (file, r) = try await web.download(from: u, delegate: meter)
        guard (r as? HTTPURLResponse)?.statusCode == 200 else { try? FileManager.default.removeItem(at: file); throw Failure(message: "설치 파일을 내려받지 못했습니다.") }
        return file
    }

    /// 앱이 놓인 자리를 바꿀 수 있나. 설치하지 않고 dmg에서 바로 열었거나, 직접 만들어 서명한 사람을 알 수 없는 앱이면 바꾸지 않는다.
    private var replaceable: Bool {
        !app.path.contains("/AppTranslocation/") && [app, app.deletingLastPathComponent()].allSatisfy { FileManager.default.isWritableFile(atPath: $0.path) } && (try? Self.signer(of: app)) != nil
    }

    // MARK: 바꾸기

    /// 새 버전에서 달라진 점과 업데이트 단추를 보인다
    func show() { if !installing { card = state == .none ? nil : .offer } }
    /// 바뀐 뒤에 달라진 점을 보인다
    func showDone() { if arrived != nil { card = .done } }
    /// 바꾸기 시작한 뒤에는 닫을 수 없다. 받는 중이면 받는 일은 이어지고, 앱을 끌 때 바뀐다.
    func dismiss() { guard !installing else { return }; if card == .done { arrived = nil }; wanted = false; card = nil }

    /// 지금 업데이트. 아직 받는 중이면 받는 대로 바꾼다.
    func install() {
        switch state {
        case .none: card = nil
        case .manual: card = nil; Browser.open(Self.page)
        case .loading: wanted = true; card = .working
        case .ready: begin()
        }
    }
    private func begin() { guard !installing else { return }; installing = true; card = .working; step = .close; Quit.now() }

    /// 바뀐 앱이 처음 켜졌다. 사용자가 시킨 업데이트면 끝났다고 보이고, 끌 때 저절로 바뀐 것이면 작게 알린다.
    private func greet() {
        guard let r = Settings.store.object(forKey: "updated") as? [String: Any] else { return }
        Settings.store.set(nil, forKey: "updated")
        if let why = r["problem"] as? String { card = .failed(why); return }
        guard r["version"] as? String == version else { return }
        arrived = News(version: version, text: r["text"] as? String ?? "")
        if r["asked"] as? Bool == true { card = .done }
    }

    /// 앱이 끝나기 직전에 부른다. 받아 둔 것이 있으면 통째로 바꾼다. 설치 파일을 열어 보던 중이면 닫을 때까지 기다린다. 그냥 끝내면 열린 채로 남는다.
    func finish(reopen: Bool = true) async {
        for _ in 0..<50 where opening { try? await Task.sleep(for: .milliseconds(100)) }
        if let staged {
            let app = app; if installing { await Self.pause(); step = .swap; await Self.pause() }
            do {
                try await Task.detached(priority: .userInitiated) { try Self.swap(app, with: staged) }.value; Log.app.info("새 버전으로 바꿈")
                Settings.store.set(["version": Self.version(of: app), "text": news.version == Self.version(of: app) ? news.text : "", "asked": installing] as [String: Any], forKey: "updated")
            } catch {
                Log.app.error("새 버전으로 바꾸지 못함: \(error.localizedDescription, privacy: .public)")
                if installing { Settings.store.set(["problem": error.localizedDescription], forKey: "updated") }
            }
        }
        discard()
        guard installing, reopen else { return }
        step = .open; await Self.pause()
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh")          // 이 앱이 다 끝난 뒤에 연다
        p.arguments = ["-c", "while kill -0 \"$0\" 2>/dev/null; do sleep 0.1; done; exec /usr/bin/open \"$1\"", "\(getpid())", app.path]
        try? p.run()
    }

    /// 순식간에 끝나는 단계도 눈으로 따라갈 수 있게 잠깐 머문다
    private static func pause() async { try? await Task.sleep(for: .milliseconds(500)) }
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
}

/// 내려받은 바이트를 알려 준다
private final class Meter: NSObject, URLSessionTaskDelegate {
    private let report: @MainActor (Int64, Int64) -> Void
    private var watching: NSKeyValueObservation?
    init(_ report: @escaping @MainActor (Int64, Int64) -> Void) { self.report = report }
    func urlSession(_ s: URLSession, didCreateTask t: URLSessionTask) {
        watching = t.observe(\.countOfBytesReceived) { [report] t, _ in let n = t.countOfBytesReceived, all = t.countOfBytesExpectedToReceive; Task { @MainActor in report(n, all) } }
    }
}
