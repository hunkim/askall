import SwiftUI

/// 오른쪽 위의 업데이트 알림. 받는 동안에는 조용히, 다 받으면 눈에 띄게 보인다. 하던 일을 막지 않고, 누를 때만 화면을 연다.
struct UpdateCapsule: View {
    @ObservedObject var updater: Updater
    static let blue = Color(0x2A62F5, 0x3D74FF)

    var body: some View {
        Group {
            switch updater.state {
            case .loading: quiet("새 버전 받는 중", "새 버전 \(updater.news.version)을 받고 있습니다") { updater.show() } icon: { Ring(part: updater.got, width: 2).frame(width: 12, height: 12) }
            case .ready(let v): loud("새 버전 \(v) 업데이트", "새 버전 \(v)을 받아 두었습니다. 그냥 두면 앱을 끌 때 바뀝니다.")
            case .manual(let v): loud("새 버전 \(v) 받기", "새 버전 \(v)이 나왔습니다")
            case .none:
                if let a = updater.arrived, updater.card == nil {
                    quiet("업데이트 완료 · \(a.version)", "달라진 점 보기") { updater.showDone() } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(Service.hermes.tint) }
                }
            }
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
        .animation(.spring(duration: 0.4), value: updater.state).animation(.spring(duration: 0.4), value: updater.arrived)
    }
    private func loud(_ title: String, _ help: String) -> some View {
        Button { updater.show() } label: {
            Label(title, systemImage: "arrow.down.circle.fill").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white).lineLimit(1).fixedSize()
                .padding(.leading, 9).padding(.trailing, 12).frame(height: 28).background(Self.blue, in: Capsule())
                .shadow(color: Self.blue.opacity(0.35), radius: 7, y: 2).contentShape(Capsule())
        }.buttonStyle(.plain).help(help)
    }
    private func quiet(_ title: String, _ help: String, action: @escaping () -> Void, @ViewBuilder icon: () -> some View) -> some View {
        Button(action: action) {
            HStack(spacing: 6) { icon(); Text(title).monospacedDigit() }.font(.system(size: 12.5, weight: .medium)).foregroundStyle(Color.ink).lineLimit(1).fixedSize()
                .padding(.horizontal, 11).frame(height: 28).background(Color.card.opacity(0.8), in: Capsule()).overlay(Capsule().strokeBorder(Color.hairline)).contentShape(Capsule())
        }.buttonStyle(.plain).help(help)
    }
}

/// 창 위에 뜨는 업데이트 화면. 달라진 점을 보이고, 바꾸는 동안에는 어디까지 했는지 한 단계씩 보인다.
struct UpdateCard: View {
    @ObservedObject var updater: Updater
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack {
            if let card = updater.card {
                Color.black.opacity(0.3).contentShape(Rectangle()).onTapGesture { if card != .working { updater.dismiss() } }.accessibilityHidden(true).transition(.opacity)
                VStack(spacing: 18) { panel(card) }
                    .padding(.horizontal, 28).padding(.top, 30).padding(.bottom, 22).frame(width: 440)
                    .clipShape(RoundedRectangle(cornerRadius: 22)).overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(Color.hairline))
                    .background { RoundedRectangle(cornerRadius: 22).fill(Color.card).shadow(color: .black.opacity(0.28), radius: 36, y: 14) }
                    .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
                    .transition(still ? .opacity : .scale(scale: 0.95).combined(with: .opacity))
                    .onAppear { NSApplication.shared.keyWindow?.makeFirstResponder(nil) }          // 뒤에 있는 입력창과 웹 화면이 글쇠를 받지 않게
            }
        }
        .animation(.spring(duration: 0.35), value: updater.card).animation(.easeOut(duration: 0.35), value: updater.step)
    }

    @ViewBuilder private func panel(_ card: Updater.Card) -> some View {
        let v = updater.news.version
        Group {
            switch card {
            case .looking:
                head("새 버전을 확인하는 중…", "지금 버전 \(updater.version)") { AppMark(ring: nil) }
                buttons { plain("닫기", .cancelAction) { updater.dismiss() } }
            case .latest:
                head("가장 새로운 버전입니다", "Ask All \(updater.version)") { AppMark(badge: "checkmark", color: Service.hermes.tint) }
                buttons { main("확인") { updater.dismiss() } }
            case .offer:
                head("새 버전이 나왔습니다", ["Ask All \(v)", size, "지금 버전 \(updater.version)"].filter { !$0.isEmpty }.joined(separator: "  ·  ")) { AppMark() }
                notes(updater.news.text)
                small(offer)
                buttons { plain("나중에", .cancelAction) { updater.dismiss() }; main(manual ? "내려받기 페이지 열기" : "지금 업데이트") { updater.install() } }
            case .working:
                head("업데이트하는 중", "Ask All \(updater.version)  →  \(v)") { AppMark(ring: progress) }
                steps
                if updater.step.rawValue < Updater.Step.close.rawValue { buttons { plain("나중에", .cancelAction) { updater.dismiss() } } }
                else { small("잠시 뒤에 앱이 저절로 다시 열립니다.") }
            case .failed(let why):
                head("업데이트하지 못했습니다", "지금 버전 \(updater.version)은 그대로 쓸 수 있습니다") { AppMark(badge: "exclamationmark", color: .danger) }
                Text(why).font(.system(size: 13)).foregroundStyle(Color.ink).multilineTextAlignment(.center).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Button("직접 내려받기") { Browser.open(Updater.page) }.buttonStyle(.link).font(.system(size: 12.5))
                buttons { plain("닫기", .cancelAction) { updater.dismiss() }; main("다시 시도") { Task { await updater.check(byHand: true) } } }
            case .done:
                head("업데이트를 마쳤습니다", "Ask All \(updater.version)") { AppMark(badge: "checkmark", color: Service.hermes.tint) }
                notes(updater.arrived?.text ?? "")
                buttons { main("계속하기") { updater.dismiss() } }
            }
        }.transition(.asymmetric(insertion: .opacity, removal: .identity))          // 앞 화면이 비쳐 겹치지 않게 바로 치운다
    }

    // MARK: 부분

    private var manual: Bool { if case .manual = updater.state { true } else { false } }
    private var size: String { updater.news.size > 0 ? Self.bytes(updater.news.size) : "" }
    private static func bytes(_ n: Int64) -> String { String(format: "%.1fMB", Double(n) / 1_000_000) }
    private var offer: String {
        if manual { return "지금 자리에서는 저절로 바꿀 수 없습니다. 내려받아 응용 프로그램 폴더에 넣어 주세요." }
        return (updater.talking() ? "지금 업데이트하면 화면의 대화는 닫힙니다.\n" : "") + "나중에 하면 앱을 끌 때 저절로 바뀝니다."
    }
    /// 받는 일이 절반, 나머지 단계가 절반이다
    private var progress: Double { updater.step == .download ? updater.got * 0.5 : [0.5, 0.55, 0.7, 0.85, 1][updater.step.rawValue] }

    private func head(_ title: String, _ sub: String, @ViewBuilder mark: () -> some View) -> some View {
        VStack(spacing: 12) {
            mark()
            VStack(spacing: 5) {
                Text(title).font(.system(size: 19, weight: .bold)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                Text(sub).font(.system(size: 12.5)).monospacedDigit().foregroundStyle(Color.inkSoft)
            }
        }
    }
    @ViewBuilder private func notes(_ text: String) -> some View {
        if !text.isEmpty {
            let t = MarkdownText(source: text, tint: Service.daum.tint).environment(\.openURL, OpenURLAction { Browser.open($0); return .handled }).padding(.horizontal, 16).padding(.vertical, 14)
            VStack(alignment: .leading, spacing: 7) {
                Text("달라진 점").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.inkSoft).padding(.leading, 4)
                ViewThatFits(in: .vertical) { t.fixedSize(horizontal: false, vertical: true); ScrollView { t } }
                    .frame(maxHeight: 250).fixedSize(horizontal: false, vertical: true).background(Color.inset, in: RoundedRectangle(cornerRadius: 14))
            }
        }
    }
    private var steps: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Updater.Step.allCases, id: \.self) { s in
                let now = updater.step.rawValue, done = s.rawValue < now, here = s.rawValue == now
                HStack(spacing: 10) {
                    Group {
                        if done { Image(systemName: "checkmark.circle.fill").font(.system(size: 15)).foregroundStyle(Service.hermes.tint) }
                        else if here { Ring(part: nil, width: 2).frame(width: 13, height: 13) }
                        else { Circle().strokeBorder(Color.hairline, lineWidth: 1.5).frame(width: 14, height: 14) }
                    }.frame(width: 18, height: 18)
                    Text(["새 버전 내려받기", "서명과 공증 확인", "쓰던 앱 닫기", "새 버전으로 바꾸기", "다시 열기"][s.rawValue]).font(.system(size: 13.5, weight: here ? .semibold : .regular)).foregroundStyle(done || here ? Color.ink : .inkSoft)
                    Spacer()
                    if s == .download, updater.news.size > 0 {
                        Text(done ? size : "\(Self.bytes(Int64(updater.got * Double(updater.news.size)))) / \(size)").font(.system(size: 12)).monospacedDigit().foregroundStyle(Color.inkSoft)
                    }
                }.accessibilityElement(children: .combine).accessibilityValue(done ? "끝남" : here ? "하는 중" : "기다리는 중")
            }
        }.padding(.horizontal, 18).padding(.vertical, 16).background(Color.inset, in: RoundedRectangle(cornerRadius: 14))
    }
    private func small(_ s: String) -> some View { Text(s).font(.system(size: 12)).foregroundStyle(Color.inkSoft).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true) }
    private func buttons(@ViewBuilder _ b: () -> some View) -> some View { HStack(spacing: 10) { b() }.padding(.top, 2) }
    private func main(_ title: String, _ act: @escaping () -> Void) -> some View { wide(title, .white, UpdateCapsule.blue, act).keyboardShortcut(.defaultAction) }
    private func plain(_ title: String, _ key: KeyboardShortcut, _ act: @escaping () -> Void) -> some View { wide(title, .ink, .inset, act).keyboardShortcut(key) }
    private func wide(_ title: String, _ ink: Color, _ fill: Color, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(ink).frame(maxWidth: .infinity).frame(height: 38).background(fill, in: RoundedRectangle(cornerRadius: 11)).contentShape(RoundedRectangle(cornerRadius: 11))
        }.buttonStyle(.plain)
    }
}

/// 앱 아이콘. 둘레에 얼마나 되었는지를 그리거나, 귀퉁이에 결과를 붙인다.
private struct AppMark: View {
    var rings = false, part: Double?, badge = "", color = Color.clear
    init() {}
    init(ring: Double?) { rings = true; part = ring }
    init(badge: String, color: Color) { self.badge = badge; self.color = color }
    var body: some View {
        Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(width: 68, height: 68)
            .overlay(alignment: .bottomTrailing) {
                if !badge.isEmpty { Image(systemName: badge).font(.system(size: 12, weight: .heavy)).foregroundStyle(Color.card).frame(width: 25, height: 25).background(color, in: Circle()).overlay(Circle().stroke(Color.card, lineWidth: 3)).offset(x: 5, y: 5) }
            }
            .frame(width: 100, height: 100).overlay { if rings { Ring(part: part, width: 5) } }.padding(.vertical, rings ? 0 : -10)
            .accessibilityHidden(true)
    }
}

/// 둥근 진행 표시. part가 nil이면 얼마나 걸릴지 모르는 일이라 계속 돈다.
private struct Ring: View {
    let part: Double?, width: CGFloat
    @State private var turn = false
    var body: some View {
        ZStack {
            Circle().stroke(Color.hairline, lineWidth: width)
            Circle().trim(from: 0, to: part.map { max(0.02, $0) } ?? 0.28).stroke(UpdateCapsule.blue, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(part == nil && turn ? 270 : -90)).animation(part == nil ? .linear(duration: 0.9).repeatForever(autoreverses: false) : nil, value: turn).animation(.easeOut(duration: 0.3), value: part)
        }
        .onAppear { turn = true }
        .accessibilityElement().accessibilityLabel("진행").accessibilityValue(part.map { "\(Int($0 * 100))%" } ?? "하는 중")
    }
}
