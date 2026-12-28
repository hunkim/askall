import SwiftUI
import WebKit

struct ContentView: View {
    @ObservedObject var model: AskModel
    @ObservedObject var updater: Updater
    @State private var dragStart: [CGFloat]?
    @State private var over = false          // 파일을 끌고 창 위에 있다

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                UpdateCapsule(updater: updater)
            }.padding(.trailing, Board.edge).frame(height: 42)
            GeometryReader { g in board(g.size) }
            composer.padding(.horizontal, Board.edge).padding(.bottom, 18)
        }
        .background(LinearGradient(colors: [.canvasTop, .canvasBottom], startPoint: .top, endPoint: .bottom))
        .onDrop(of: [.fileURL, .image], isTargeted: $over) { model.basket.drop($0) }          // 칸의 입력창 밖이면 어디에 놓아도 모두에게 묻는 입력창에 붙는다
        .disabled(updater.card != nil).accessibilityHidden(updater.card != nil)
        .overlay { UpdateCard(updater: updater) }
        .onChange(of: updater.card == nil) { if $1 { model.focusCount += 1 } }
        .ignoresSafeArea(edges: .top)
        .frame(minWidth: 860, minHeight: 680)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            for e in [model.solar, model.hermes] { e.readModel(); if e.missing { Task { await e.check() } } }
            Task { await model.freebuff.check() }
        }
    }

    // MARK: 질문

    /// 모두에게 묻는 입력창. 대화가 있으면 왼쪽에 새 대화 단추가 나온다. 단추가 드나들어도 입력창이 움직이지 않게 양쪽에 자리를 비워 둔다.
    private var composer: some View {
        HStack(alignment: .bottom, spacing: 10) {
            Color.clear.frame(width: 104, height: 37).overlay(alignment: .trailing) {
                if model.talking { CapsuleButton("새 대화", "square.and.pencil", "모두 새 대화 (⌘N)", large: true, action: model.newChat) }
            }.padding(.bottom, 6)
            AskField(hint: model.hint, text: $model.draft, running: model.running, focusCount: model.focusCount, basket: model.basket, over: over, send: model.send, stop: model.stop).frame(maxWidth: 780)
            Color.clear.frame(width: 104, height: 1)
        }.frame(maxWidth: .infinity)
    }

    // MARK: 네 칸

    /// 웹 화면과 터미널이 다시 만들어지지 않게 자리만 옮긴다
    private func board(_ size: CGSize) -> some View {
        let b = Board(size: size, split: model.split)
        return ZStack(alignment: .topLeading) {
            place(AnswerPane(service: .solar, engine: model.solar, draft: model.drafts[0]), b.frames[0])
            place(AnswerPane(service: .hermes, engine: model.hermes, draft: model.drafts[1]), b.frames[1])
            place(DaumPane(engine: model.daum, draft: model.drafts[2]), b.frames[2])
            place(FreebuffPane(engine: model.freebuff, draft: model.drafts[3]), b.frames[3])
            ForEach(0..<(b.columns - 1), id: \.self) { i in
                place(handle(i, b), CGRect(x: b.frames[i].maxX, y: 4, width: Board.gap, height: max(0, size.height - 20)))
            }
        }.frame(width: size.width, height: size.height, alignment: .topLeading)
    }
    private func place(_ v: some View, _ r: CGRect) -> some View { v.frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY) }

    /// 칸 사이를 끌어 너비를 바꾼다
    private func handle(_ i: Int, _ b: Board) -> some View {
        Color.clear.contentShape(Rectangle())
            .onHover { if $0 { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { g in
                    let s = dragStart ?? b.widths; dragStart = s
                    model.split[b.columns] = b.moved(i, by: g.translation.width, from: s)
                }
                .onEnded { _ in dragStart = nil })
            .accessibilityHidden(true)
    }
}

/// 네 칸의 자리. 넓으면 나란히, 좁으면 두 칸씩 두 줄로 놓는다.
struct Board {
    static let edge: CGFloat = 16, gap: CGFloat = 14, between: CGFloat = 20
    static let least: [CGFloat] = [290, 280, 330, 320]          // 칸마다 이보다 좁아지지 않는다
    let columns: Int, widths: [CGFloat], frames: [CGRect]

    /// split: 한 줄에 놓인 칸 수마다 칸들이 나눠 갖는 비율
    init(size: CGSize, split: [Int: [CGFloat]]) {
        let n = size.width - Self.edge * 2 - Self.gap * 3 >= Self.least.reduce(0, +) ? 4 : 2
        let total = size.width - Self.edge * 2 - Self.gap * CGFloat(n - 1)
        var w = split[n]!.map { $0 * total }
        for i in 0..<n where w[i] < Self.least(i, n) {          // 모자란 만큼 가장 여유 있는 칸에서 가져온다
            let k = (0..<n).filter { $0 != i }.max { w[$0] - Self.least($0, n) < w[$1] - Self.least($1, n) }!
            w[k] -= Self.least(i, n) - w[i]; w[i] = Self.least(i, n)
        }
        let rows = CGFloat(4 / n), h = max(0, (size.height - 20 - Self.between * (rows - 1)) / rows)
        columns = n; widths = w
        frames = (0..<4).map { i in
            CGRect(x: Self.edge + w[..<(i % n)].reduce(0, +) + Self.gap * CGFloat(i % n), y: 4 + CGFloat(i / n) * (h + Self.between), width: w[i % n], height: h)
        }
    }

    private static func least(_ i: Int, _ n: Int) -> CGFloat { n == 4 ? least[i] : max(least[i], least[i + 2]) }

    /// i번째 경계를 x만큼 옮긴 비율
    func moved(_ i: Int, by x: CGFloat, from s: [CGFloat]) -> [CGFloat] {
        let d = min(max(x, Self.least(i, columns) - s[i]), s[i + 1] - Self.least(i + 1, columns)), total = s.reduce(0, +)
        var w = s; w[i] += d; w[i + 1] -= d
        return w.map { $0 / total }
    }
}

/// 답변 한 칸. 이름표는 위쪽 가장자리에 걸친다.
struct PaneCard<Trailing: View, Content: View>: View {
    let service: Service
    var note = "", model = "", buttons = 0          // 오른쪽 위 단추 수
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) { Spacer(); trailing }.padding(.horizontal, 8).frame(height: 40)
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color.card)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.hairline))
        .shadow(color: .black.opacity(0.06), radius: 10, y: 4)
        .overlay(alignment: .top) {
            PaneTitle(right: buttons == 0 ? 14 : 12 + CGFloat(buttons) * 26) {
                Text(note).font(.system(size: 11.5)).foregroundStyle(Color.inkSoft).lineLimit(1)
                tag
            }
        }
    }
    private var tag: some View {
        HStack(spacing: 6) {
            Image(systemName: service.symbol).font(.system(size: 12, weight: .semibold))
            (Text(service.name).fontWeight(.bold) + Text(model.isEmpty ? "" : ": " + ModelChoice.name(model)).fontWeight(.medium))
                .font(.system(size: 13)).lineLimit(1).truncationMode(.tail)
        }
        .foregroundStyle(Color(0x141C33, 0x141C33)).padding(.horizontal, 13).frame(height: 28)
        .background(service.hue, in: Capsule())
        .help(model.isEmpty ? service.name : "사용 중인 모델: \(model)")
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
}

/// 안내는 왼쪽에, 이름표는 가운데에 놓는다. 모델 이름이 길어 안내를 가리게 되면 이름표가 오른쪽으로 비켜 준다.
struct PaneTitle: Layout {
    let right: CGFloat          // 오른쪽 단추의 자리
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { CGSize(width: proposal.width ?? 0, height: 40) }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let note = subviews[0].sizeThatFits(.unspecified).width, from = note > 0 ? 16 + note + 9 : right
        let width = subviews[1].sizeThatFits(ProposedViewSize(width: max(0, b.width - right - from), height: 28)).width
        subviews[0].place(at: CGPoint(x: b.minX + 16, y: b.minY + 20), anchor: .leading, proposal: .unspecified)
        subviews[1].place(at: CGPoint(x: b.minX + max(from, (b.width - width) / 2), y: b.minY - 4), proposal: ProposedViewSize(width: width, height: 28))
    }
}

/// 입력창에 커서를 둔다. macOS는 이때 적던 글을 모두 선택하고, 그대로 이어서 치면 글이 지워진다. 그래서 글의 끝에 놓는다.
@MainActor private func typeHere(_ focused: FocusState<Bool>.Binding) {
    let had = focused.wrappedValue; focused.wrappedValue = true
    guard !had else { return }
    Task {
        for _ in 0..<10 {
            try? await Task.sleep(for: .milliseconds(15))
            for case let t as NSTextView in NSApplication.shared.windows.map(\.firstResponder) where t.isFieldEditor && t.selectedRange().length > 0 && t.selectedRange().length == t.string.utf16.count {
                return t.setSelectedRange(NSRange(location: t.string.utf16.count, length: 0))
            }
        }
    }
}

/// 맨 아래의 입력창. 네 곳 모두에 보낸다.
struct AskField: View {
    let hint: String
    @Binding var text: String
    let running: Bool, focusCount: Int
    @ObservedObject var basket: Basket
    var attaches = true, over = false          // 둥둥이의 입력창에는 파일을 붙이지 않는다
    let send: () -> Void, stop: () -> Void
    @FocusState private var focused: Bool
    @State private var keys: Any?

    /// Shift+Enter를 줄바꿈으로 쓴다. 입력창이 원래 줄바꿈으로 받는 Option+Enter로 바꿔 넘긴다.
    private static func shiftReturn(_ e: NSEvent) -> NSEvent {
        guard [36, 76].contains(e.keyCode), e.modifierFlags.intersection([.shift, .command, .control, .option]) == .shift,
              let t = e.window?.firstResponder as? NSTextView, t.isFieldEditor, t.isEditable else { return e }
        return NSEvent.keyEvent(with: e.type, location: e.locationInWindow, modifierFlags: .option, timestamp: e.timestamp, windowNumber: e.windowNumber, context: nil,
                                characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: e.isARepeat, keyCode: e.keyCode) ?? e
    }

    var body: some View {
        let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || basket.busy > 0
        VStack(alignment: .leading, spacing: 2) {
            if attaches, !basket.files.isEmpty || !basket.problem.isEmpty { BasketRow(basket: basket, daum: true).padding(.top, 6).padding(.trailing, 12) }
            HStack(alignment: .bottom, spacing: 8) {
                if attaches { ClipButton(size: 17, action: basket.choose).padding(.leading, -10).padding(.trailing, -4).padding(.bottom, 2) }
                TextField(basket.files.isEmpty ? hint : "첨부한 파일에 대해 물어 보세요", text: $text, axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 17)).lineLimit(1...6).foregroundStyle(Color.ink).tint(Service.daum.tint)
                    .focused($focused).onSubmit(send).padding(.vertical, 8)
                if running {
                    Button(action: stop) { RoundMark(symbol: "stop.fill", fill: .inset, mark: .ink, size: 12) }
                        .buttonStyle(.plain).help("중지 (⌘.)").accessibilityLabel("중지")
                }
                Button(action: send) { RoundMark(symbol: "arrow.up", fill: empty ? .hairline.opacity(0.55) : .ink, mark: empty ? .inkSoft : .onInk, size: 15) }
                    .buttonStyle(.plain).disabled(empty).help("보내기 (Enter)").accessibilityLabel("보내기")
            }
        }
        .padding(.leading, 20).padding(.trailing, 8).padding(.vertical, 6)
        .background(Color.card, in: RoundedRectangle(cornerRadius: 25))
        .overlay(RoundedRectangle(cornerRadius: 25).strokeBorder(over ? Service.daum.tint : Color.hairline, lineWidth: over ? 2 : 1))
        .shadow(color: .black.opacity(0.10), radius: 14, y: 5)
        .contentShape(RoundedRectangle(cornerRadius: 25)).onTapGesture { typeHere($focused) }
        .onAppear { typeHere($focused); if keys == nil { keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: Self.shiftReturn) } }
        .onDisappear { if let k = keys { NSEvent.removeMonitor(k); keys = nil } }
        .onChange(of: focusCount) { typeHere($focused) }
        .onChange(of: basket.files.count) { if $1 > $0 { typeHere($focused) } }
        .modifier(PastesFiles(basket: basket, on: attaches, focused: $focused))
    }
}

/// 입력창의 둥근 단추
struct RoundMark: View {
    let symbol: String, fill: Color, mark: Color, size: CGFloat
    var width: CGFloat = 36
    var body: some View {
        Image(systemName: symbol).font(.system(size: size, weight: .bold)).foregroundStyle(mark)
            .frame(width: width, height: width).background(fill, in: Circle()).contentShape(Circle())
    }
}

/// 칸 아래의 입력창. 그 칸에만 묻는다. 답하는 중이고 적은 글이 없으면 단추가 중지로 바뀐다.
struct PaneField: View {
    let service: Service, running: Bool
    @ObservedObject var draft: Draft
    @ObservedObject var basket: Basket
    let ask: (String, [URL]) -> Void, stop: () -> Void
    @FocusState private var focused: Bool
    @State private var over = false

    init(service: Service, running: Bool, draft: Draft, ask: @escaping (String, [URL]) -> Void, stop: @escaping () -> Void) {
        self.service = service; self.running = running; self.draft = draft; basket = draft.basket; self.ask = ask; self.stop = stop
    }

    private func send() {
        let q = AskModel.clean(draft.text)
        guard !q.isEmpty, basket.busy == 0 else { return }
        draft.text = ""; ask(q, basket.take())
    }

    var body: some View {
        let empty = draft.text.allSatisfy(\.isWhitespace) || basket.busy > 0, stops = running && empty
        VStack(alignment: .leading, spacing: 0) {
            if !basket.files.isEmpty || !basket.problem.isEmpty { BasketRow(basket: basket, daum: service == .daum).padding(.top, 8).padding(.leading, -5).padding(.trailing, 4) }
            HStack(alignment: .bottom, spacing: 6) {
                ClipButton(size: 13, action: basket.choose).padding(.leading, -7).padding(.trailing, -4).padding(.bottom, 3.5)
                TextField(basket.files.isEmpty ? "\(service.name)에만 물어보기" : "첨부한 파일에 대해 물어보기", text: $draft.text, axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 13)).lineLimit(1...4).foregroundStyle(Color.ink).tint(service.tint)
                    .focused($focused).onSubmit(send).padding(.vertical, 8)
                Button(action: stops ? stop : send) {
                    RoundMark(symbol: stops ? "stop.fill" : "arrow.up", fill: stops ? .card : empty ? .clear : .ink, mark: stops ? .ink : empty ? .inkSoft.opacity(0.7) : .onInk, size: stops ? 9 : 11, width: 24)
                }
                .buttonStyle(.plain).disabled(empty && !stops).padding(.vertical, 4)
                .help(stops ? "\(service.name)만 중지" : "\(service.name)에만 보내기 (Enter)").accessibilityLabel(stops ? "\(service.name) 중지" : "\(service.name)에 보내기")
            }
        }
        .padding(.leading, 13).padding(.trailing, 5)
        .background(Color.inset, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(service.tint, lineWidth: over ? 2 : 0))
        .contentShape(RoundedRectangle(cornerRadius: 16)).onTapGesture { typeHere($focused) }
        .onDrop(of: [.fileURL, .image], isTargeted: $over) { basket.drop($0) }
        .onChange(of: basket.files.count) { if $1 > $0 { typeHere($focused) } }
        .modifier(PastesFiles(basket: basket, on: true, focused: $focused))
        .onChange(of: draft.focusCount) { typeHere($focused) }
        .padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 12)
    }
}

/// 글이 있는 둥근 단추
struct CapsuleButton: View {
    let title: String, symbol: String, help: String, large: Bool, action: () -> Void
    init(_ title: String, _ symbol: String, _ help: String, large: Bool = false, action: @escaping () -> Void) { self.title = title; self.symbol = symbol; self.help = help; self.large = large; self.action = action }
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.system(size: large ? 13.5 : 12.5, weight: .medium)).foregroundStyle(Color.ink).lineLimit(1).fixedSize()
                .padding(.horizontal, large ? 14 : 11).frame(height: large ? 37 : 28).background(Color.card.opacity(large ? 1 : 0.8), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.hairline)).shadow(color: .black.opacity(large ? 0.07 : 0), radius: 8, y: 3).contentShape(Capsule())
        }.buttonStyle(.plain).help(help)
    }
}

/// 이 칸만 새 대화로 시작하는 단추. 칸마다 같은 자리(오른쪽 끝)에 둔다.
struct NewChatButton: View {
    let service: Service, draft: Draft, action: () -> Void
    var body: some View { IconButton("square.and.pencil", "\(service.name)만 새 대화") { action(); draft.focus() } }
}

struct IconButton: View {
    let symbol: String, label: String, action: () -> Void
    init(_ symbol: String, _ label: String, action: @escaping () -> Void) { self.symbol = symbol; self.label = label; self.action = action }
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(Color.inkSoft).frame(width: 26, height: 26).contentShape(Rectangle())
        }.buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
}

/// 웹 화면을 그대로 보여 준다
struct WebPane: NSViewRepresentable {
    let web: WKWebView
    func makeNSView(context: Context) -> WKWebView { web }
    func updateNSView(_ v: WKWebView, context: Context) {}
}

/// 꺼졌거나 연결되지 않았을 때의 안내
struct Notice: View {
    let service: Service, text: String
    var button = "", action: () -> Void = {}
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: service.symbol).font(.system(size: 30)).foregroundStyle(service.hue)
            Text(text).font(.system(size: 13)).foregroundStyle(Color.inkSoft).multilineTextAlignment(.center).textSelection(.enabled)
            if !button.isEmpty { Button(button, action: action) }
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 칸 아래쪽의 한 줄 안내와 단추
struct FootNote<Buttons: View>: View {
    let text: String
    @ViewBuilder var buttons: Buttons
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { label.fixedSize(); Spacer(minLength: 4); buttons }
            VStack(alignment: .leading, spacing: 10) { label.fixedSize(horizontal: false, vertical: true); HStack(spacing: 8) { Spacer(minLength: 0); buttons } }
        }.controlSize(.small).padding(.horizontal, 18).padding(.vertical, 12)
    }
    private var label: some View { Text(text).font(.system(size: 12)).foregroundStyle(Color.inkSoft) }
}

struct DaumPane: View {
    @ObservedObject var engine: Daum
    let draft: Draft
    var body: some View {
        PaneCard(service: .daum, note: engine.note, buttons: engine.asked ? 3 : 2) {
            IconButton("line.3.horizontal", "Daum 메뉴: 지난 대화, 설정, 로그인", action: engine.menu)
            IconButton("safari", "브라우저에서 열기") { if let u = engine.web.url { Browser.open(u) } }
            if engine.asked { NewChatButton(service: .daum, draft: draft, action: engine.newChat) }
        } content: {
            VStack(spacing: 0) {
                if !engine.place.isEmpty {          // 로그인 화면을 흉내 낸 곳에 암호를 넣지 않도록, 길면 앞을 줄이고 주인을 알 수 있는 끝을 남긴다
                    Text(engine.place).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.head).textSelection(.enabled)
                        .frame(maxWidth: .infinity).padding(.horizontal, 14).padding(.vertical, 6).background(Color.inset).accessibilityLabel("지금 보이는 사이트: \(engine.place)")
                }
                WebPane(web: engine.web)
                    .overlay { if engine.offline { Notice(service: .daum, text: "Daum에 연결하지 못했습니다.\n인터넷 연결을 확인해 주세요.", button: "다시 시도", action: engine.start).background(Color.card) } }
                if !engine.left.isEmpty { FootNote(text: "Daum이 받지 않는 파일은 빼고 물었습니다: \(engine.left)") { EmptyView() } }
                PaneField(service: .daum, running: engine.busy, draft: draft, ask: engine.ask, stop: engine.stop)
            }
        }
    }
}

/// 진짜 freebuff는 뒤의 터미널에서 돌고, 앞에는 그 대화를 다른 칸과 같은 모양으로 보인다.
struct FreebuffPane: View {
    @ObservedObject var engine: Freebuff
    let draft: Draft
    private var off: Bool { engine.state == .off || engine.state == .missing }
    private var terminal: Bool { engine.shown && !off }          // 터미널이 앞에 있으면 거기에 바로 친다
    var body: some View {
        PaneCard(service: .freebuff, note: engine.note, model: engine.model, buttons: (off ? 0 : 1) + (engine.asked ? 1 : 0)) {
            if !off { IconButton(engine.shown ? "text.bubble" : "terminal", engine.shown ? "대화로 돌아가기" : "freebuff 화면 보기", action: engine.toggle) }
            if engine.asked { NewChatButton(service: .freebuff, draft: draft, action: engine.newChat) }
        } content: {
            VStack(spacing: 0) {
                WebPane(web: engine.view).accessibilityHidden(!terminal)
                    .overlay {
                        if !terminal {
                            VStack(spacing: 0) {
                                front.frame(maxWidth: .infinity, maxHeight: .infinity)
                                foot
                                if engine.state != .missing { PaneField(service: .freebuff, running: engine.state == .running, draft: draft, ask: engine.ask, stop: engine.stop) }
                            }.background(Color.card)
                        }
                    }
                if terminal { foot }
            }
        }
    }

    @ViewBuilder private var front: some View {
        let turns = engine.turns, waiting = engine.waiting
        VStack(spacing: 0) {
            if engine.state == .off, !engine.agreed {
                Notice(service: .freebuff, text: "freebuff는 명령을 실행하거나 파일을 고칠 때 승인을 묻지 않습니다.\n\n약관에서 다른 프로그램을 거쳐 쓰는 것을 제한하므로, 여기서 쓰면 freebuff 계정이 막힐 수도 있습니다.", button: engine.asked ? "켜고 질문 보내기" : "알고 켜기", action: engine.agree)
            } else if engine.state == .missing {
                InstallGuide(service: .freebuff, command: engine.installer, check: engine.check)
            } else if turns.isEmpty, waiting.isEmpty {
                if engine.state == .off { Notice(service: .freebuff, text: "freebuff가 꺼져 있습니다", button: "다시 켜기", action: engine.start) } else { Blank(service: .freebuff) }
            } else {
                TalkView(service: .freebuff, history: turns.dropLast()) {
                    if let t = turns.last { TurnView(service: .freebuff, turn: t, busy: engine.busy) }
                    if !engine.busy, waiting.isEmpty, !engine.talk.next.isEmpty { Suggestions(items: engine.talk.next, pick: draft.add) }
                    ForEach(Array(waiting.enumerated()), id: \.offset) { i, q in
                        QueuedQuestion(text: q.text, files: q.files, note: engine.state == .login ? "로그인하면 보냅니다" : "앞 답변이 끝나면 보냅니다") { engine.drop(i) }
                    }
                }
            }
            if !off { ForEach(Array(engine.ads.enumerated()), id: \.offset) { _, ad in AdCard(ad: ad) { engine.press($0, of: ad) } } }
        }
    }

    @ViewBuilder private var foot: some View {
        switch engine.state {
        case .login: FootNote(text: engine.asked ? "로그인하면 질문을 보냅니다" : "로그인이 필요합니다") { Button("로그인", action: engine.signIn) }
        case .taken:
            FootNote(text: "freebuff를 다른 창이나 앱에서 쓰고 있습니다. 여기서 쓰면 그쪽은 끊깁니다.") {
                Button("취소", action: engine.giveUp)
                Button("여기서 쓰기", action: engine.takeOver)
            }
        case .off where engine.agreed && !engine.turns.isEmpty: FootNote(text: "freebuff가 꺼져 있습니다") { Button("다시 켜기", action: engine.start) }
        default: EmptyView()
        }
    }
}

/// freebuff가 띄운 광고. freebuff는 광고로 운영되므로 숨기지 않고, 같은 글을 앱의 글꼴로 보인다. 누르면 freebuff의 그 자리를 누른다.
struct AdCard: View {
    let ad: Freebuff.Ad, press: (Freebuff.Ad.Piece) -> Void
    /// 좁은 터미널에서 줄이 바뀐 글은 한 문단으로 잇는다
    private var rows: [[Freebuff.Ad.Piece]] {
        var out: [[Freebuff.Ad.Piece]] = [], plain = false
        for r in ad.rows {
            let one = r.count == 1 && r[0].look == 0
            if one, plain, let a = out.last?.first { out[out.count - 1] = [.init(x: a.x, y: a.y, t: a.t + " " + r[0].t, look: 0, right: false)] } else { out.append(r) }
            plain = one
        }
        return out
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    ForEach(Array(r.enumerated()), id: \.offset) { i, p in
                        if p.right, i > 0 { Spacer(minLength: 4) }
                        Button { press(ad.rows.joined().first { $0.x == p.x && $0.y == p.y } ?? p) } label: { piece(p) }.buttonStyle(.plain)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 13).padding(.vertical, 11)
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.hairline)).contentShape(RoundedRectangle(cornerRadius: 12))
        .onTapGesture { if let p = ad.rows.first?.first { press(p) } }
        .padding(.horizontal, 18).padding(.vertical, 10)
    }
    @ViewBuilder private func piece(_ p: Freebuff.Ad.Piece) -> some View {
        if p.button {
            Text(p.t).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.ink).padding(.horizontal, 10).padding(.vertical, 4).background(Color.inset, in: Capsule())
        } else {
            Text(p.t).font(.system(size: p.bold ? 13 : 12, weight: p.bold ? .semibold : .regular)).foregroundStyle(p.bold ? Color.ink : p.link ? Service.freebuff.tint : .inkSoft).multilineTextAlignment(.leading)
        }
    }
}

/// 답 끝에 권하는 다음 질문. 단추에 적힌 말과 보낼 글이 다를 수 있고 freebuff는 묻지 않고 명령을 실행하므로, 누르면 입력창에 넣기만 하고 보내는 것은 사람이 한다.
struct Suggestions: View {
    let items: [FreebuffChat.Next], pick: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, n in
                Button { pick(n.prompt) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "arrow.turn.down.right").font(.system(size: 10)).foregroundStyle(Color.inkSoft)
                        Text(n.label).font(.system(size: 13)).foregroundStyle(Color.ink).multilineTextAlignment(.leading)
                    }
                    .padding(.horizontal, 13).padding(.vertical, 7).overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(Color.hairline)).contentShape(RoundedRectangle(cornerRadius: 15))
                }.buttonStyle(.plain).help(n.prompt)
            }
        }
    }
}

struct AnswerPane: View {
    let service: Service
    @ObservedObject var engine: AgentEngine
    let draft: Draft

    var body: some View {
        PaneCard(service: service, model: engine.model, buttons: engine.question.isEmpty ? 0 : 1) {
            if !engine.question.isEmpty { NewChatButton(service: service, draft: draft, action: engine.newChat) }
        } content: {
            if engine.missing {
                InstallGuide(service: service, check: engine.check)
            } else {
                VStack(spacing: 0) {
                    if engine.question.isEmpty, engine.status.isEmpty, engine.signInCode == nil { Blank(service: service) }
                    else { TalkView(service: service, history: engine.history, card: engine.permissions.first?.id) { now } }
                    if engine.kind == .solar, !engine.signedIn, engine.signInCode == nil {
                        FootNote(text: engine.needsLogin ? "로그인하면 질문을 보냅니다" : engine.hasKey ? "로그인하면 웹 검색도 씁니다" : "로그인이 필요합니다") {
                            Button(engine.signingIn ? "로그인 중…" : "로그인", action: engine.signIn).disabled(engine.signingIn)
                        }
                    }
                    PaneField(service: service, running: engine.phase == .running, draft: draft, ask: { engine.ask($0, files: $1) }, stop: engine.stop)
                }
            }
        }
    }

    @ViewBuilder private var now: some View {
        if let code = engine.signInCode { SignInCard(code: code, url: engine.signInURL, cancel: engine.cancelSignIn) }
        if !engine.question.isEmpty { Bubble(text: engine.question, files: engine.given) }
        if !engine.tools.isEmpty { ToolList(tools: engine.tools, tint: service.tint).id(engine.history.count) }
        AnswerBody(service: service, answer: engine.answer, files: engine.files)
        if !engine.status.isEmpty { StatusLine(text: engine.status, failed: engine.phase == .failed, busy: engine.phase == .running && engine.permissions.isEmpty) }
        if let command = engine.needsModel {
            CommandBox(command: command)
            HStack(spacing: 8) { Button("복사하고 터미널 열기") { Handoff.toTerminal(command) }; Button("다시 물어보기", action: engine.retry) }
        }
        if engine.tired, engine.phase != .running { CapsuleButton("이어서 하기", "arrow.forward", "멈춘 데서부터 이어서 합니다") { engine.ask(AgentEngine.goOn) }.padding(.bottom, 8) }
        // 한 번에 하나만 묻는다. 두 장이 함께 있으면 첫 장이 사라진 자리로 다음 장이 올라와, 두 번 누른 손이 보지 못한 것까지 허용한다
        ForEach(engine.permissions.prefix(1)) { p in PermissionCard(permission: p, left: engine.permissions.count - 1) { engine.reply(p, option: $0) }.padding(.bottom, 14).id("card" + p.id) }
        if engine.phase != .running { AnswerFoot(answer: engine.answer, elapsed: engine.elapsed) }
        ForEach(Array(engine.queued.enumerated()), id: \.offset) { i, q in
            QueuedQuestion(text: q.text, files: q.files, note: engine.signingIn || engine.needsLogin ? "로그인하면 보냅니다" : engine.needsModel != nil ? "모델을 고르면 보냅니다" : "앞 답변이 끝나면 보냅니다") { if i < engine.queued.count { engine.queued.remove(at: i) } }
        }
    }
}

/// 아직 묻지 않았을 때
struct Blank: View {
    let service: Service
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: service.symbol).font(.system(size: 30)).foregroundStyle(service.hue)
            Text(service.hint).font(.system(size: 13)).foregroundStyle(Color.inkSoft).multilineTextAlignment(.center)
        }.padding(24).offset(y: -20).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 지난 질문과 답 아래에 지금 것이 온다. 이어서 물으면 새 질문이 칸 맨 위로 올라온다.
struct TalkView<Now: View>: View {
    let service: Service, history: [AgentEngine.Turn]
    var card: String?                   // 맨 앞의 승인 카드
    @ViewBuilder var now: Now
    var body: some View {
        GeometryReader { g in
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        ForEach(history) { TurnView(service: service, turn: $0).equatable() }
                        VStack(alignment: .leading, spacing: 14) { now }
                            .frame(maxWidth: .infinity, minHeight: history.isEmpty ? 0 : max(0, g.size.height - 20), alignment: .topLeading).id("now")
                    }.padding(.horizontal, 18).padding(.bottom, 14)
                }
                .onChange(of: history.count) { _, n in
                    if n > 0 { DispatchQueue.main.async { withAnimation(.easeOut(duration: 0.25)) { scroller.scrollTo("now", anchor: .top) } } }
                }
                .onChange(of: card) { _, id in          // 긴 답을 읽는 중이어도 승인 카드가 보이게 한다
                    if let id { DispatchQueue.main.async { withAnimation(.easeOut(duration: 0.25)) { scroller.scrollTo("card" + id, anchor: .bottom) } } }
                }
            }
        }
    }
}

/// 질문 하나와 그 답. 지난 것은 새 답을 쓰는 동안 다시 그리지 않는다.
struct TurnView: View, Equatable {
    let service: Service, turn: AgentEngine.Turn
    var busy = false
    static func == (a: Self, b: Self) -> Bool { a.turn == b.turn && a.busy == b.busy }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Bubble(text: turn.question, files: turn.given)
            if !turn.tools.isEmpty { ToolList(tools: turn.tools, tint: service.tint) }
            AnswerBody(service: service, answer: turn.answer, files: turn.files)
            if !turn.status.isEmpty { StatusLine(text: turn.status, failed: turn.failed, busy: busy) }
            if !busy { AnswerFoot(answer: turn.answer, elapsed: turn.elapsed) }
        }
    }
}

/// 줄 서서 기다리는 질문
struct QueuedQuestion: View {
    let text: String, files: [URL], note: String, drop: () -> Void
    var body: some View {
        VStack(alignment: .trailing, spacing: 3) {
            Bubble(text: text, files: files).opacity(0.55)
            HStack(spacing: 2) {
                Text(note).font(.system(size: 11.5)).foregroundStyle(Color.inkSoft)
                IconButton("xmark", "보내지 않기", action: drop)
            }
        }.frame(maxWidth: .infinity, alignment: .trailing)
    }
}

struct Bubble: View {
    let text: String
    var files: [URL] = []
    var body: some View {
        if !files.isEmpty {
            VStack(alignment: .trailing, spacing: 5) { ForEach(files, id: \.self) { FileChip(url: $0) } }
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.bottom, -8)
        }
        Text(text).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Color.onInk).textSelection(.enabled)
            .padding(.horizontal, 13).padding(.vertical, 8).background(Color.ink, in: RoundedRectangle(cornerRadius: 15))
            .padding(.leading, 30).frame(maxWidth: .infinity, alignment: .trailing)
    }
}

struct AnswerBody: View {
    let service: Service, answer: String, files: [URL]
    var body: some View {
        if !answer.isEmpty { MarkdownText(source: answer, files: files, tint: service.tint).environment(\.openURL, OpenURLAction(handler: open)) }
    }

    /// 웹 링크는 브라우저로 연다. 답변이 가리키는 파일은 찾아 둔 파일일 때만 열고, 나머지는 Finder에서 보여 주기만 한다. 다른 앱을 실행하는 주소는 열지 않는다.
    func open(_ url: URL) -> OpenURLAction.Result {
        guard ["file", "sandbox"].contains(url.scheme?.lowercased() ?? "file") else { Browser.open(url); return .handled }
        let u = URL(fileURLWithPath: url.path, relativeTo: WorkDir.of(service)).standardizedFileURL          // [보고서](report.html)처럼 이름만 적기도 한다
        if let made = files.last(where: { $0.lastPathComponent == u.lastPathComponent }) { MadeFiles.open(made) }
        else if FileManager.default.fileExists(atPath: u.path) { MadeFiles.reveal(u) }
        return .handled
    }
}

struct StatusLine: View {
    let text: String, failed: Bool, busy: Bool
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if failed { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.danger) }
            else if busy { ProgressView().controlSize(.mini) }
            Text(text).textSelection(.enabled).foregroundStyle(failed ? Color.danger : Color.inkSoft)
        }.font(.system(size: 13))
    }
}

/// 답변 아래의 복사 버튼과 걸린 시간
struct AnswerFoot: View {
    let answer: String, elapsed: Double?
    @State private var copied = false
    var body: some View {
        if !answer.isEmpty {
            HStack(spacing: 4) {
                IconButton(copied ? "checkmark" : "doc.on.doc", "답변 복사") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(answer, forType: .string)
                    copied = true
                    Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
                }
                if let elapsed { Text(String(format: "%.1f초", elapsed)).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(Color.inkSoft) }
            }.padding(.leading, -6).padding(.top, -8)
        }
    }
}

/// 실행한 도구 목록. 접어 두면 횟수만 보인다.
struct ToolList: View {
    let tools: [AgentEngine.Tool], tint: Color
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.easeOut(duration: 0.15)) { open.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(open ? 90 : 0))
                    Text("도구 \(tools.count)회 사용").font(.system(size: 12.5, weight: .medium))
                    Spacer(minLength: 8)
                    let kinds = tools.map { Self.symbol($0.title) }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
                    ForEach(kinds.prefix(5), id: \.self) { Image(systemName: $0).font(.system(size: 11)) }
                }.foregroundStyle(Color.inkSoft).padding(.horizontal, 11).frame(height: 32).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if open {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(tools) { t in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: Self.symbol(t.title)).font(.system(size: 11)).foregroundStyle(tint).frame(width: 16)
                            Text(t.title).font(.system(size: 12)).foregroundStyle(Color.ink).lineLimit(2).textSelection(.enabled)
                            Spacer(minLength: 4)
                            if t.status == "failed" { Text("실패").font(.system(size: 11, weight: .medium)).foregroundStyle(Color.danger) }
                            else if t.status != "completed" { ProgressView().controlSize(.mini) }
                        }
                    }
                }.padding(.horizontal, 11).padding(.top, 2).padding(.bottom, 11)
            }
        }
        .background(Color.inset, in: RoundedRectangle(cornerRadius: 10))
    }

    private static let symbols: [(String, String)] = [
        ("browser|chrome", "globe"), ("artifact|hwp|parse_doc", "doc.richtext"), ("terminal|bash|execute|job_", "terminal"),
        ("desktop|computer", "macwindow"), ("agent|delegate", "person.2"), ("schedule|cron", "calendar"), ("plan|todo", "checklist"),
        ("memory|session_", "brain"), ("web|search|fetch|extract", "magnifyingglass"), ("read|write|edit|patch|file|glob|grep", "doc.text"),
        ("image|vision", "photo"),
    ]
    static func symbol(_ title: String) -> String {
        let name = title.prefix { $0 != ":" }.lowercased()
        return symbols.first { name.range(of: $0.0, options: .regularExpression) != nil }?.1 ?? "wrench.and.screwdriver"
    }
}

/// SolarWorks 기기 로그인 코드. 사용자가 브라우저에 직접 입력한다.
struct SignInCard: View {
    let code: String, url: URL?
    let cancel: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("브라우저에 이 코드를 입력하세요").font(.system(size: 14, weight: .bold))
            Text(code).font(.system(size: 30, weight: .semibold, design: .monospaced)).textSelection(.enabled)
            HStack {
                Button("코드 복사") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(code, forType: .string) }
                if let url { Button("브라우저 다시 열기") { Browser.open(url) } }
                Button("취소", action: cancel)
            }
        }
        .foregroundStyle(Color.ink).padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.inset, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Service.solar.hue))
    }
}

/// 승인이 필요한 작업. 고를 수 있는 것은 각 프로그램이 보내 준 선택지다.
struct PermissionCard: View {
    let permission: AgentEngine.Permission, left: Int          // left: 이다음에 물을 것
    let choose: (String) -> Void
    @State private var height: CGFloat = 0          // 내용 전체의 높이
    @State private var ready = false                // 다른 것을 누르려던 손이 막 나타난 단추를 누르지 않게 잠깐 뒤에 눌린다
    private static let room: CGFloat = 170

    /// 보이지 않거나 글의 방향을 바꾸는 글자를 드러낸다. 실제와 다르게 보이는 명령을 허용하지 않게 한다.
    static func plain(_ s: String) -> String {
        s.unicodeScalars.map { c in
            let hidden = [.control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .unassigned].contains(c.properties.generalCategory) || [0x115F, 0x1160, 0x2800, 0x3164, 0xFFA0].contains(c.value)
            return hidden && c != "\n" && c != "\t" ? "⟨U+\(String(format: "%04X", c.value))⟩" : String(c)
        }.joined()
    }

    var body: some View {
        let title = Self.plain(permission.title), detail = Self.plain(permission.what.detail), more = Self.plain(permission.what.more)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "hand.raised.fill").foregroundStyle(Service.solar.tint)
                Text("실행해도 될까요?").font(.system(size: 14, weight: .bold))
                if left > 0 { Text("다음에 \(left)개 더").font(.system(size: 12)).foregroundStyle(Color.inkSoft) }
            }
            // 이 표시가 있는 명령은 SolarWorks의 샌드박스(작업 폴더에만 쓰게 하는 막)를 벗어나 실행된다
            if permission.free { Text("샌드박스 밖에서 실행됩니다. 작업 폴더가 아닌 곳의 파일도 고치거나 지울 수 있습니다.").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.danger) }
            // 제목에 명령이 이미 들어 있으면 두 번 보여 주지 않는다
            if detail.isEmpty || !title.contains(detail) { Text(title).font(.system(size: 13)).textSelection(.enabled) }
            if !detail.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(detail).foregroundStyle(Color.ink)
                        if !more.isEmpty { Rectangle().fill(Color.hairline).frame(height: 1); Text(more).foregroundStyle(Color.inkSoft) }
                    }
                    .font(.system(size: 12, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10)
                    .background(GeometryReader { g in Color.clear.onAppear { height = g.size.height }.onChange(of: g.size.height) { height = $1 } })
                }
                .scrollIndicators(.visible).frame(maxHeight: Self.room).fixedSize(horizontal: false, vertical: true)
                .background(Color.card, in: RoundedRectangle(cornerRadius: 8))
                if height > Self.room + 1 {         // 긴 명령의 끝이 말없이 가려지지 않게 한다
                    let lines = (detail + "\n" + more).components(separatedBy: "\n").count - (more.isEmpty ? 1 : 0)
                    Text((lines > 1 ? "모두 \(lines)줄입니다. " : "") + "아래에 내용이 더 있으니 끝까지 내려서 확인해 주세요.").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.danger)
                }
            }
            let once = options.filter { $0.kind != "allow_always" }, lasting = options.filter { $0.kind == "allow_always" }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buttons(once); buttons(lasting) }
                VStack(alignment: .leading, spacing: 8) { HStack(spacing: 8) { buttons(once) }; HStack(spacing: 8) { buttons(lasting) } }
                VStack(alignment: .leading, spacing: 8) { buttons(once); buttons(lasting) }
            }.disabled(!ready)
            if !lasting.isEmpty {
                Text("‘묻지 않기’는 이 명령만이 아니라 같은 종류의 명령을 모두 허용합니다.").font(.system(size: 12)).foregroundStyle(Color.inkSoft)
            }
        }
        .task { try? await Task.sleep(for: .seconds(max(0.5, NSEvent.doubleClickInterval))); ready = true }
        .foregroundStyle(Color.ink).padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.inset, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Service.solar.hue, lineWidth: 1.5))
    }
    /// "항상 거절"은 Hermes가 "거절"과 똑같이 다루므로 보이지 않는다
    private var options: [(id: String, name: String, kind: String)] { permission.options.filter { $0.kind != "reject_always" } }
    /// 얼마나 허용하는지 분명하게 적는다
    static func label(_ o: (id: String, name: String, kind: String)) -> String {
        switch (o.kind, o.id) {
        case ("allow_once", _): "한 번 허용"
        case ("reject_once", _): "거절"
        case (_, "allow_session"): "이 대화에서 묻지 않기"
        case (_, "allow_always"): "앞으로 묻지 않기"
        default: o.name
        }
    }
    private func buttons(_ some: [(id: String, name: String, kind: String)]) -> some View {
        ForEach(some, id: \.id) { o in
            Button { choose(o.id) } label: {
                Text(Self.label(o))
                    .font(.system(size: 13, weight: .semibold)).fixedSize().padding(.horizontal, 14).frame(height: 30)
                    .foregroundStyle(o.kind == "allow_once" ? Color.onInk : Color.ink)
                    .background(o.kind == "allow_once" ? Color.ink : Color.card, in: Capsule())
                    .overlay(Capsule().strokeBorder(o.kind == "allow_once" ? .clear : Color.hairline)).contentShape(Capsule())
            }.buttonStyle(.plain)
        }
    }
}
