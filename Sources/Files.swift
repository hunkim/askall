import SwiftUI
import UniformTypeIdentifiers

/// 프로그램마다 따로 쓰는 작업 폴더. 같은 질문을 받은 프로그램들이 같은 이름으로 만든 파일을 서로 덮어쓰지 않게 한다.
enum WorkDir {
    static let root: URL = {
        #if STRESS
        if let d = ProcessInfo.processInfo.environment["STRESS_DIR"] { return URL(fileURLWithPath: d) }   // 쓰고 있는 앱의 폴더와 섞지 않는다
        #endif
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("AskAll/work")
    }()
    static func of(_ s: Service) -> URL {
        let u = root.appendingPathComponent(s.name)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
}

/// 답변에 나온 파일을 찾고 연다
enum MadeFiles {
    /// 눌렀을 때 바로 여는 문서. 실행될 수 있는 나머지는 Finder에서 보여 주기만 한다.
    private static let documents: Set<String> = ["html", "htm", "pdf", "md", "txt", "csv", "tsv", "json", "xml", "yaml", "yml", "log", "rtf",
        "png", "jpg", "jpeg", "gif", "webp", "heic", "svg", "mp3", "m4a", "wav", "aiff", "mp4", "mov",
        "doc", "docx", "xls", "xlsx", "ppt", "pptx", "hwp", "hwpx", "pages", "numbers", "key", "epub", "ics"]
    /// 문서처럼 이름 지은 바로 가기가 실행 파일을 가리킬 수 있으므로 실제 파일을 본다
    static func opens(_ u: URL) -> Bool { [u, u.resolvingSymlinksInPath()].allSatisfy { documents.contains($0.pathExtension.lowercased()) } }

    /// 그 종류의 파일을 여는 앱. 파일마다 따로 적혀 있을 수 있는 앱(터미널 등)은 따르지 않는다.
    static func app(_ u: URL) -> URL? { UTType(filenameExtension: u.pathExtension).flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) } }

    #if STRESS
    static var pressed: [String] = []            // 테스트에서는 다른 앱을 띄우지 않고 기록만 한다
    static func open(_ u: URL) { pressed.append((opens(u) ? "열기 " : "Finder ") + u.lastPathComponent) }
    static func reveal(_ u: URL) { pressed.append("Finder " + u.lastPathComponent) }
    #else
    static func open(_ u: URL) {
        guard opens(u), let a = app(u) else { return reveal(u) }
        NSWorkspace.shared.open([u], withApplicationAt: a, configuration: NSWorkspace.OpenConfiguration())
    }
    static func reveal(_ u: URL) { NSWorkspace.shared.activateFileViewerSelecting([u]) }
    #endif

    /// 글에 적힌 파일 중 실제로 있는 것. 경로 전체가 적힌 파일과, 작업 폴더에 이번에 생긴 파일의 이름을 찾는다.
    static func find(in text: String, since: Date, workDir: URL) async -> [URL] {
        await Task.detached(priority: .userInitiated) { mentioned(in: text, since: since, workDir: workDir) }.value
    }
    static func mentioned(in text: String, since: Date, workDir: URL) -> [URL] {
        let given = workDir.standardizedFileURL.appendingPathComponent(Attach.box).path + "/"
        var found: [URL] = []
        func add(_ u: URL) {
            let u = u.standardizedFileURL
            guard found.count < 8, !found.contains(u), isFile(u) else { return }
            if u.path.hasPrefix(given), let at = try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, at < since.addingTimeInterval(-1) { return }          // 질문에 붙인 파일 그대로다
            found.append(u)
        }
        for line in text.components(separatedBy: "\n") { paths(in: line).forEach(add) }
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey, .isDirectoryKey], said = Said(text), end = Date().addingTimeInterval(5)
        let all = FileManager.default.enumerator(at: workDir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants])
        while found.count < 8, Date() < end, let u = all?.nextObject() as? URL {
            guard let v = try? u.resourceValues(forKeys: Set(keys)) else { continue }
            if v.isDirectory == true, bulky.contains(u.lastPathComponent) { all?.skipDescendants() }
            guard v.isRegularFile == true, let changed = v.contentModificationDate, changed >= since.addingTimeInterval(-1), said.has(u) else { continue }
            add(u)
        }
        return found
    }
    /// 내려받은 부품이 수천 개씩 든 폴더. 답변이 만든 문서는 여기에 없다.
    private static let bulky: Set<String> = ["node_modules", "venv", "site-packages", "__pycache__", "target", "Pods", "DerivedData"]

    /// 파일 이름을 찾아볼 글. Finder의 한글 이름은 자모가 풀려 있을 수 있어 모아서 견준다.
    struct Said {
        private let plain: String, decoded: String?
        init(_ text: String) {
            let whole = text.precomposedStringWithCanonicalMapping
            plain = whole; decoded = whole.contains("%") ? whole.removingPercentEncoding.flatMap { $0 == whole ? nil : $0 } : nil
        }
        func has(_ u: URL) -> Bool {
            let n = u.lastPathComponent.precomposedStringWithCanonicalMapping
            return plain.contains(n) || decoded?.contains(n) == true
        }
    }

    /// "/Users/…/Application Support/…/a.html" 처럼 공백이 든 경로도 찾는다: 시작점마다 확장자에서 끊어 보며 있는 파일을 고른다
    private static func paths(in line: String) -> [URL] {
        guard line.contains("/") else { return [] }
        let start = try! NSRegularExpression(pattern: #"(?<![\w/.:~])(?:sandbox:|file://)?(~?/)(?=[^\s/])"#)
        let end = try! NSRegularExpression(pattern: #"\.[A-Za-z0-9]{1,8}(?![A-Za-z0-9])"#)
        let ns = String(line.prefix(20_000)) as NSString          // 아주 긴 줄에서 오래 걸리지 않게 한다. 경로는 1,024자를 넘지 못한다
        var out: [URL] = [], from = 0
        for s in start.matches(in: line, range: NSRange(location: 0, length: ns.length)) where s.range.location >= from {
            let a = s.range(at: 1).location
            for e in end.matches(in: line, range: NSRange(location: a, length: min(1024, ns.length - a))).prefix(12) {
                let raw = ns.substring(with: NSRange(location: a, length: NSMaxRange(e.range) - a))
                let hit = [raw, raw.removingPercentEncoding ?? raw].map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }.first(where: isFile)
                if let hit { out.append(hit); from = NSMaxRange(e.range); break }
            }
        }
        return out
    }
    private static func isFile(_ u: URL) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: u.path, isDirectory: &dir) && !dir.boolValue
    }
}

/// 답변이 만든 파일. 누르면 열리고, 오른쪽 단추로 Finder에서 본다.
struct FileButton: View {
    let url: URL, tint: Color
    @State private var over = false
    var body: some View {
        HStack(spacing: 0) {
            Button { MadeFiles.open(url) } label: {
                HStack(spacing: 10) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 30, height: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(url.lastPathComponent).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.middle)
                        Text(MadeFiles.opens(url) ? "눌러서 열기" : "눌러서 Finder에서 보기").font(.system(size: 11)).foregroundStyle(tint)
                    }
                    Spacer(minLength: 4)
                }
                .padding(.vertical, 8).padding(.leading, 10).contentShape(Rectangle())
            }.buttonStyle(.plain).help(url.path)
            Button { MadeFiles.reveal(url) } label: {
                Image(systemName: "folder").foregroundStyle(Color.inkSoft).frame(width: 38, height: 46).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Finder에서 보기").accessibilityLabel("Finder에서 보기")
        }
        .background(Color.inset, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(over ? tint : Color.hairline, lineWidth: 1))
        .frame(maxWidth: 420, alignment: .leading)
        .onHover { over = $0 }
    }
}
