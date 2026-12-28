import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// 보낼 질문과 함께 보낼 파일
struct Ask: Equatable, ExpressibleByStringLiteral {
    var text: String, files: [URL]
    init(_ text: String, _ files: [URL] = []) { self.text = text; self.files = files }
    init(stringLiteral s: String) { self.init(s) }
}

/// 질문에 붙인 파일. 원본은 건드리지 않는다: 붙일 때 베껴 두고, 보낼 때 프로그램마다 그 작업 폴더에 사본을 하나씩 준다.
/// 같은 디스크에서는 복제(APFS)라서 큰 파일도 바로 끝나고 자리를 더 쓰지 않는다.
enum Attach {
    static let most = 10, largest = 500 << 20
    /// 앱을 끝낼 때 치운다. 갑자기 꺼졌으면 다음에 SolarServer가 치운다 (이름의 숫자는 만든 앱의 프로세스 번호)
    private static let desk = FileManager.default.temporaryDirectory.appendingPathComponent("askall-\(getpid())-files")

    static func clear() { try? FileManager.default.removeItem(at: desk) }

    private static func place(_ name: String) throws -> URL {
        let at = desk.appendingPathComponent(String(UUID().uuidString.prefix(8)).lowercased())
        try FileManager.default.createDirectory(at: at, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return at.appendingPathComponent(clean(name))
    }
    /// 이름은 질문 속의 경로로도 쓰인다. 경로를 끊거나 다르게 읽히게 하는 글자를 뺀다.
    static func clean(_ name: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:\"'`<>|*?#@").union(.controlCharacters).union(.newlines)
        let s = String(String.UnicodeScalarView(name.precomposedStringWithCanonicalMapping.unicodeScalars.map { bad.contains($0) ? "_" : $0 }))
        let u = s as NSString, kind = u.pathExtension
        let stem = String((kind.isEmpty ? s : u.deletingPathExtension).drop { $0 == "." || $0 == "-" || $0 == " " }.prefix(60))
        return (stem.isEmpty ? "파일" : stem) + (kind.isEmpty ? "" : "." + kind)
    }

    /// 사본을 만든다. 만들지 못하면 까닭을 돌려준다.
    static func copy(_ from: URL) -> Result<URL, Failure> {
        let u = from.resolvingSymlinksInPath(), name = from.lastPathComponent
        guard let v = try? u.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]) else { return .failure(Failure(message: "\(name)을(를) 읽지 못했습니다.")) }
        guard v.isRegularFile == true else { return .failure(Failure(message: "폴더는 붙일 수 없습니다. 압축하거나 안의 파일을 골라 주세요.")) }
        guard v.fileSize ?? 0 <= largest else { return .failure(Failure(message: "\(name)이(가) 너무 큽니다. 500MB까지 붙일 수 있습니다.")) }
        do {
            // iPhone 사진(HEIC)은 받지 못하는 곳이 많아 JPEG로 바꾼다
            if ["heic", "heif"].contains(u.pathExtension.lowercased()), let d = jpeg(u, side: nil) {
                let to = try place((name as NSString).deletingPathExtension + ".jpg"); try d.write(to: to); return .success(to)
            }
            let to = try place(name); try FileManager.default.copyItem(at: u, to: to)
            return .success(to)
        } catch { return .failure(Failure(message: "\(name)을(를) 읽지 못했습니다.")) }
    }
    static func keep(_ data: Data, as name: String) -> URL? {
        guard let to = try? place(name), (try? data.write(to: to)) != nil else { return nil }
        return to
    }

    /// 프로그램의 작업 폴더에 사본을 준다. 이미 준 것은 그대로 쓴다.
    static func give(_ files: [URL], to s: Service) -> [URL] {
        let folder = WorkDir.of(s).appendingPathComponent(box), disk = FileManager.default
        return files.map { u in
            if u.path.hasPrefix(folder.path + "/") { return u }
            let at = folder.appendingPathComponent(u.deletingLastPathComponent().lastPathComponent), to = at.appendingPathComponent(u.lastPathComponent)
            if disk.fileExists(atPath: to.path) { return to }
            do {
                try disk.createDirectory(at: at, withIntermediateDirectories: true)
                // freebuff는 10MB가 넘는 그림을 버린다
                if s == .freebuff, isPicture(u), (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 > 10 << 20, let p = picture(u) {
                    let small = to.deletingPathExtension().appendingPathExtension("jpg"); try p.data.write(to: small); return old(small)
                }
                try disk.copyItem(at: u, to: to); return old(to)
            }
            catch { Log.app.error("파일을 건네지 못함"); return u }
        }
    }
    /// 방금 찍은 그림도 이번 답이 만든 파일(MadeFiles)로 보이지 않게 날짜를 조금 앞당긴다. 프로그램이 사본을 고치면 그때는 보인다.
    private static func old(_ u: URL) -> URL {
        let before = Date().addingTimeInterval(-60)
        if let at = try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, at > before { try? FileManager.default.setAttributes([.modificationDate: before], ofItemAtPath: u.path) }
        return u
    }
    static let box = "attachments"
    /// 작업 폴더에서 본 위치
    static func path(_ u: URL) -> String { ([box] + u.pathComponents.suffix(2)).joined(separator: "/") }

    // MARK: 질문에 적기

    /// 파일의 위치를 질문 끝에 적는다. 프로그램이 자기 도구로 읽는다.
    static func listed(_ q: String, _ paths: [String]) -> String { paths.isEmpty ? q : q + title + paths.map { "\n- \"\($0)\"" }.joined() }
    private static let title = "\n\n첨부한 파일:"
    /// listed를 되돌린다. 저장된 질문에서 앱이 적은 것을 뗀다.
    static func split(_ s: String) -> (text: String, paths: [String]) {
        guard let r = s.range(of: title, options: .backwards) else { return (s, []) }
        let lines = s[r.upperBound...].split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        guard !lines.isEmpty, lines.allSatisfy({ $0.hasPrefix("- \"\(box)/") && $0.hasSuffix("\"") }) else { return (s, []) }
        return (String(s[..<r.lowerBound]), lines.map { String($0.dropFirst(3).dropLast()) })
    }

    // MARK: 그림

    static let pictures: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "bmp", "tif", "tiff"]
    static func isPicture(_ u: URL) -> Bool { pictures.contains(u.pathExtension.lowercased()) }
    /// 모델에 바로 보일 그림. 크거나 흔하지 않은 형식이면 JPEG로 줄인다.
    static func picture(_ u: URL, limit: Int = 512 << 10) -> (data: Data, type: String)? {
        guard isPicture(u) else { return nil }
        let kind = u.pathExtension.lowercased(), plain = ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif", "webp": "image/webp"][kind]
        if let plain, let size = try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= limit, let d = try? Data(contentsOf: u) { return (d, plain) }
        return jpeg(u, side: 2000).map { ($0, "image/jpeg") }
    }
    private static func jpeg(_ u: URL, side: Int?) -> Data? {
        guard let s = CGImageSourceCreateWithURL(u as CFURL, nil), let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return nil }
        // 사진에 적힌 방향대로 돌려서 만든다
        let o: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: min(side ?? max(w, h), max(w, h))]
        let out = NSMutableData()
        guard let i = CGImageSourceCreateThumbnailAtIndex(s, 0, o as CFDictionary), let d = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, i, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(d) ? out as Data : nil
    }

    // MARK: Daum

    /// Daum이 받는 것. 입력창에서 정한 규칙이다: 종류, 한 번에 다섯 개, 모두 합쳐 100MB 미만.
    static let daumKinds: Set<String> = ["pdf", "doc", "docx", "ppt", "pptx", "xls", "xlsx", "csv", "tsv", "hwp", "hwpx", "png", "jpg", "jpeg", "webp", "bmp", "tif", "tiff"]
    static func forDaum(_ files: [URL]) -> (ok: [URL], left: [URL]) {
        var ok: [URL] = [], left: [URL] = [], size = 0
        for u in files {
            let n = (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if daumKinds.contains(u.pathExtension.lowercased()), ok.count < 5, size + n < 100 << 20 { ok.append(u); size += n } else { left.append(u) }
        }
        return (ok, left)
    }
    static func names(_ files: [URL]) -> String { files.count > 2 ? "\(files[0].lastPathComponent) 등 \(files.count)개" : files.map(\.lastPathComponent).joined(separator: ", ") }

    // MARK: 붙여넣기

    /// 클립보드의 파일이나 그림. 글이 있으면 글로 붙여 넣게 둔다.
    static func pasted(_ p: NSPasteboard) -> [URL] {
        if let u = p.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !u.isEmpty { return u }
        guard p.string(forType: .string) == nil else { return [] }
        let png = p.data(forType: .png) ?? p.data(forType: .tiff).flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }
        return png.flatMap { keep($0, as: "붙여넣은 그림.png") }.map { [$0] } ?? []
    }
}

/// 입력창 하나에 담긴 파일
@MainActor
final class Basket: ObservableObject {
    @Published private(set) var files: [URL] = []
    @Published private(set) var problem = ""
    @Published private(set) var busy = 0          // 베끼는 중인 것

    func add(_ urls: [URL]) {
        problem = ""
        guard !urls.isEmpty else { return }
        busy += 1
        Task {
            let made = await Task.detached(priority: .userInitiated) { urls.prefix(Attach.most + 1).map(Attach.copy) }.value
            busy -= 1
            for r in made {
                switch r {
                case .success(let u): if files.count < Attach.most { files.append(u) } else { problem = "파일은 \(Attach.most)개까지 붙일 수 있습니다." }
                case .failure(let e): problem = e.message
                }
            }
        }
    }
    /// 끌어 놓은 것. 웹 화면이나 사진 앱에서 온 그림은 파일이 아닐 수 있다.
    func drop(_ items: [NSItemProvider]) -> Bool {
        let some = items.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) || $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }
        for i in some {
            if i.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                _ = i.loadObject(ofClass: URL.self) { u, _ in if let u { Task { @MainActor in self.add([u]) } } }
            } else {
                i.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { u, _ in          // 이 안에서만 있는 파일이다
                    if let u, case .success(let kept) = Attach.copy(u) { Task { @MainActor in self.add([kept]) } }
                }
            }
        }
        return !some.isEmpty
    }
    func choose() {
        let p = NSOpenPanel(); p.allowsMultipleSelection = true; p.canChooseDirectories = false; p.prompt = "첨부"
        guard let w = NSApplication.shared.keyWindow else { return }
        p.beginSheetModal(for: w) { r in if r == .OK { self.add(p.urls) } }
    }
    func remove(_ u: URL) { files.removeAll { $0 == u }; problem = "" }
    /// 보낼 파일을 꺼내고 비운다
    func take() -> [URL] { defer { files = []; problem = "" }; return files }
}

/// 붙인 파일 하나
struct FileChip: View {
    let url: URL
    var remove: (() -> Void)?
    var body: some View {
        HStack(spacing: 6) {
            Button { MadeFiles.open(url) } label: {
                HStack(spacing: 6) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 18, height: 18)
                    Text(url.lastPathComponent).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.middle).frame(maxWidth: 170).fixedSize(horizontal: true, vertical: false)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help(url.lastPathComponent)
            if let remove {
                Button(action: remove) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Color.inkSoft).frame(width: 18, height: 18).contentShape(Rectangle()) }
                    .buttonStyle(.plain).help("빼기").accessibilityLabel("\(url.lastPathComponent) 빼기")
            }
        }
        .padding(.leading, 8).padding(.trailing, remove == nil ? 10 : 5).frame(height: 28)
        .background(Color.card, in: RoundedRectangle(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.hairline))
    }
}

/// 입력창 위쪽의 붙인 파일과 안내
struct BasketRow: View {
    @ObservedObject var basket: Basket
    let daum: Bool          // Daum에도 가는 입력창
    var body: some View {
        let left = daum ? Attach.forDaum(basket.files).left : []
        VStack(alignment: .leading, spacing: 5) {
            if !basket.files.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) { ForEach(basket.files, id: \.self) { u in FileChip(url: u) { basket.remove(u) } } }
                }
            }
            if !left.isEmpty { line("Daum AI에는 빼고 보냅니다: \(Attach.names(left)). PDF, 오피스, 한글 문서와 그림만 5개, 100MB까지 받습니다.") }
            if !basket.problem.isEmpty { line(basket.problem) }
        }
    }
    private func line(_ s: String) -> some View { Text(s).font(.system(size: 11.5)).foregroundStyle(Color.inkSoft).fixedSize(horizontal: false, vertical: true) }
}

struct ClipButton: View {
    let size: CGFloat, action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: "paperclip").font(.system(size: size, weight: .medium)).foregroundStyle(Color.inkSoft).frame(width: size * 1.9, height: size * 1.9).contentShape(Circle()) }
            .buttonStyle(.plain).help("파일 첨부").accessibilityLabel("파일 첨부")
    }
}

/// 입력창에 커서가 있을 때 ⌘V로 파일과 그림을 붙인다
struct PastesFiles: ViewModifier {
    let basket: Basket, on: Bool, focused: FocusState<Bool>.Binding
    @State private var keys: Any?
    static func isPaste(_ e: NSEvent) -> Bool {
        e.modifierFlags.intersection([.shift, .command, .control, .option]) == .command && (e.charactersIgnoringModifiers?.lowercased() == "v" || e.keyCode == 9 && e.charactersIgnoringModifiers?.first?.isASCII == false)          // 한글 자판에서는 ㅍ
    }
    func body(content: Content) -> some View {
        content
            .onAppear {
                guard on, keys == nil else { return }
                keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
                    guard Self.isPaste(e), focused.wrappedValue else { return e }
                    let u = Attach.pasted(.general)
                    guard !u.isEmpty else { return e }
                    basket.add(u); return nil
                }
            }
            .onDisappear { if let k = keys { NSEvent.removeMonitor(k); keys = nil } }
            // 글자를 고치는 화면은 파일을 놓으면 그 경로를 글로 적는다. 놓은 파일이 입력창까지 오게 한다
            .onChange(of: focused.wrappedValue) { _, now in
                guard on, now else { return }
                Task { try? await Task.sleep(for: .milliseconds(60)); for case let t as NSTextView in NSApplication.shared.windows.map(\.firstResponder) where t.isFieldEditor { t.unregisterDraggedTypes() } }
            }
    }
}
