import SwiftUI

/// 답변에 쓰이는 마크다운: 제목, 목록, 표, 코드, 인용, 굵게·링크
struct MarkdownText: View {
    enum Block: Equatable { case heading(Int, String), item(Int, String, String), code(String), table([[String]]), quote(String), rule, gap, text(String) }
    let source: String
    var files: [URL] = []               // 처음 언급된 줄 바로 아래에 여는 단추를 붙인다
    var tint = Color.accentColor

    var body: some View {
        let blocks = Self.parse(source), at = place(blocks)
        LazyVStack(alignment: .leading, spacing: 7) {            // 보이는 덩이만 그려야 긴 답도 가볍다
            ForEach(Array(blocks.enumerated()), id: \.offset) { i, b in
                BlockView(block: b.block, tint: tint).equatable()
                ForEach(at[i] ?? [], id: \.self) { FileButton(url: $0, tint: tint).padding(.vertical, 2) }
            }
        }
        .font(.system(size: 13.5)).lineSpacing(3.5).foregroundStyle(Color.ink).tint(tint)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func place(_ blocks: [(block: Block, raw: String)]) -> [Int: [URL]] {
        var at: [Int: [URL]] = [:]
        for f in files { at[blocks.firstIndex { MadeFiles.Said($0.raw).has(f) } ?? blocks.count - 1, default: []].append(f) }
        return at
    }

    static func parse(_ source: String) -> [(block: Block, raw: String)] {
        var out: [(block: Block, raw: String)] = [], lines = source.components(separatedBy: "\n")[...]
        while let line = lines.popFirst() {
            let t = line.trimmingCharacters(in: .whitespaces)
            if let fence = t.range(of: "^`{3,}(?=[^`]*$)", options: .regularExpression).map({ t[$0] }) {      // 여는 것과 같거나 더 긴 ```만 있는 줄에서 닫는다
                var code: [String] = []
                while let l = lines.popFirst() {
                    let end = l.trimmingCharacters(in: .whitespaces)
                    if end.count >= fence.count, end.allSatisfy({ $0 == "`" }) { break }
                    code.append(l)
                }
                let s = code.joined(separator: "\n"); out.append((.code(s), s))
            } else if t.hasPrefix("|"), let next = lines.first, next.contains("-"), next.allSatisfy({ $0.isWhitespace || "|:-".contains($0) }) {
                var rows = [cells(t)], raw = [t]; lines.removeFirst()
                while let l = lines.first?.trimmingCharacters(in: .whitespaces), l.hasPrefix("|") { rows.append(cells(l)); raw.append(l); lines.removeFirst() }
                out.append((.table(rows), raw.joined(separator: "\n")))
            } else if t.isEmpty { out.append((.gap, "")) }
            else if t.range(of: #"^(-{3,}|\*{3,}|_{3,})$"#, options: .regularExpression) != nil { out.append((.rule, "")) }
            else if let r = t.range(of: #"^#{1,6}\s+"#, options: .regularExpression) {
                out.append((.heading(t.prefix { $0 == "#" }.count, String(t[r.upperBound...])), t))
            } else if let r = t.range(of: #"^([-*+•]|\d{1,3}[.)])\s+"#, options: .regularExpression) {
                let mark = t[r].trimmingCharacters(in: .whitespaces)
                out.append((.item(line.prefix { $0 == " " || $0 == "\t" }.count, mark.first!.isNumber ? mark : "•", String(t[r.upperBound...])), t))
            } else if t.hasPrefix(">") { out.append((.quote(t.drop { $0 == ">" }.trimmingCharacters(in: .whitespaces)), t)) }
            else { out.append((.text(line), line)) }
        }
        return out
    }
    /// 표의 한 줄을 칸으로 나눈다. \|와 코드 안의 |는 글자다.
    static func cells(_ row: String) -> [String] {
        var out = [""], code = false, escaped = false
        for c in row.hasPrefix("|") ? row.dropFirst() : row[...] {
            if escaped { out[out.count - 1] += c == "|" ? "|" : "\\\(c)"; escaped = false }
            else if c == "\\" { escaped = true }
            else if c == "|", !code { out.append("") }
            else { if c == "`" { code.toggle() }; out[out.count - 1].append(c) }
        }
        if code { out = row.replacingOccurrences(of: "^\\|", with: "", options: .regularExpression).components(separatedBy: "|") }      // 짝이 없는 `
        if out.count > 1, out.last!.allSatisfy(\.isWhitespace) { out.removeLast() }
        return out.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// 굵게, 기울임, 코드, 링크가 든 한 줄
    static func inline(_ s: String) -> AttributedString {
        guard s.utf16.count < 20_000, var a = try? AttributedString(markdown: tidy(s), options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else { return AttributedString(s) }
        while let r = a.range(of: "\u{200B}") { a.removeSubrange(r) }
        // 글자로 적힌 주소와 실제로 열리는 주소가 다르면 실제 주소를 옆에 적는다
        for (link, at) in a.runs[\.link].reversed() {
            guard let link, ["http", "https"].contains(link.scheme?.lowercased() ?? ""), let real = link.host?.lowercased(), let said = address(String(a[at].characters)), real != said, !real.hasSuffix("." + said) else { continue }
            a.insert(AttributedString(" (\(real))"), at: at.upperBound)
        }
        return a
    }
    private static func address(_ s: String) -> String? {
        s.range(of: #"([A-Za-z0-9-]+\.)+[A-Za-z]{2,}"#, options: .regularExpression).map { s[$0].lowercased() }.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
    }
    /// 표준 마크다운이 한국어 답변에서 어긋나는 곳을 다듬는다. 코드와 주소는 건드리지 않는다.
    private static func tidy(_ s: String) -> String {
        guard s.contains(where: { "~*<".contains($0) }), s.utf16.count < 4_000 else { return s }          // 아주 긴 줄에서는 오래 걸려 화면이 멈춘다
        let ns = s as NSString, keep = kept.matches(in: s, range: NSRange(location: 0, length: ns.length)).map(\.range)
        var t = "", at = 0, i = 0
        for r in keep { t += ns.substring(with: NSRange(location: at, length: r.location - at)) + "\u{E000}"; at = NSMaxRange(r) }
        t += ns.substring(from: at)
        for (a, b) in [("~", "\\\\~"),                    // "20~30명"의 물결표가 취소선으로 바뀌지 않게
                       ("(?i)<br\\s*/?>", "\n"),
                       // **서울(Seoul)**은: 문장부호로 끝난 굵은 글씨 뒤에 조사가 붙으면 표준은 굵게 보지 않는다. 너비 없는 글자를 끼워 굵게 만들고 나중에 뺀다
                       ("(\\*{1,3})(?=[^\\s*])(.+?)(?<=[^\\s*])\\1", "$1\u{200B}$2\u{200B}$1")] {
            t = t.replacingOccurrences(of: a, with: b, options: .regularExpression)
        }
        return t.map { c -> String in guard c == "\u{E000}", i < keep.count else { return String(c) }; i += 1; return ns.substring(with: keep[i - 1]) }.joined()
    }
    private static let kept = try! NSRegularExpression(pattern: #"(?<!`)(`+)(?!`).+?(?<!`)\1(?!`)|\]\([^)\s]*\)|https?://[^\s<>)\]*]+"#)
}

/// 마크다운 한 덩이. 답을 받는 동안 바뀌지 않은 덩이는 다시 그리지 않는다.
struct BlockView: View, Equatable {
    let block: MarkdownText.Block, tint: Color

    var body: some View { view(block) }

    private func inline(_ s: String) -> Text { Text(MarkdownText.inline(s)) }

    @ViewBuilder private func view(_ b: MarkdownText.Block) -> some View {
        switch b {
        case .gap: Color.clear.frame(height: 1)
        case .rule: Rectangle().fill(Color.hairline).frame(height: 1).padding(.vertical, 4)
        case .text(let s): inline(s)
        case .heading(let n, let s): inline(s).font(.system(size: n == 1 ? 18 : n == 2 ? 16 : 14.5, weight: .bold)).padding(.top, 6)
        case .item(let indent, let mark, let s):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(mark).font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(tint)
                inline(s)
            }.padding(.leading, CGFloat(min(indent, 12)) * 5)
        case .quote(let s):
            inline(s).foregroundStyle(Color.inkSoft).padding(.leading, 12)
                .overlay(alignment: .leading) { Capsule().fill(Color.hairline).frame(width: 3) }
        case .code(let s):
            ScrollView(.horizontal) { Text(s).font(.system(size: 12, design: .monospaced)).lineSpacing(2).fixedSize().padding(12) }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.inset, in: RoundedRectangle(cornerRadius: 9))
        case .table(let rows): table(rows)
        }
    }

    @ViewBuilder private func table(_ rows: [[String]]) -> some View {
        let n = rows.map(\.count).max() ?? 0
        let grid = Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 0, verticalSpacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                if i > 0 { Rectangle().fill(Color.hairline).frame(height: 1).gridCellUnsizedAxes(.horizontal) }
                GridRow {
                    ForEach(0..<n, id: \.self) { k in
                        inline(k < r.count ? r[k] : "").font(.system(size: 12.5, weight: i == 0 ? .semibold : .regular)).lineSpacing(2)
                            .frame(minWidth: n > 3 ? 84 : 0, maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10).padding(.vertical, 7)
                    }
                }.background(i == 0 ? Color.inset : .clear)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.hairline))
        if n > 3 { ScrollView(.horizontal) { grid.frame(minWidth: CGFloat(n) * 104) } } else { grid }
    }
}
