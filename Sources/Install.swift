import SwiftUI

/// 프로그램이 없는 칸에 나오는 설치 순서. 앱이 대신 설치하지 않는다. 공식 페이지를 열거나, 사람이 보고 실행할 명령을 건넨다.
struct InstallGuide: View {
    let service: Service
    var command: String?                 // freebuff를 설치할 명령. npm이 없으면 nil
    let check: () async -> Void          // 설치했는지 다시 본다
    @State private var look = Look.idle
    private enum Look { case idle, now, nothing }

    static let node = URL(string: "https://nodejs.org/ko/download")!
    static let hermes = "curl -fsSL https://hermesagent.com/install.sh | bash"

    private var title: String {          // freebuff는 데스크톱 앱이 있어도 터미널용을 따로 설치해야 한다
        ["SolarWorks가 응용 프로그램 폴더에 없습니다", "Hermes가 설치되어 있지 않습니다", "", "터미널용 Freebuff가 설치되어 있지 않습니다"][service.rawValue]
    }
    private var steps: [String] {
        switch service {
        case .solar: ["공식 페이지에서 Mac용 설치 파일을 받습니다", "파일을 열어 SolarWorks를 응용 프로그램 폴더로 옮깁니다"]
        // 응용 프로그램 폴더에서 한 번 열어야 Hermes 앱이 우리가 찾는 hermes 명령을 만든다
        case .hermes: ["공식 페이지에서 Mac용 앱을 받아 응용 프로그램 폴더로 옮깁니다", "Hermes를 한 번 열어 쓸 모델을 고릅니다"]
        case .freebuff where command == nil: ["Node.js를 먼저 설치합니다. freebuff를 설치하고 실행하는 데 필요합니다", "여기로 돌아오면 다음 순서를 보여 드립니다"]
        case .freebuff: ["명령을 복사하고 터미널을 엽니다", "붙여 넣고(⌘V) Enter를 누릅니다"]
        case .daum: []
        }
    }
    private var note: String {
        (service == .freebuff ? "freebuff 약관이 다른 프로그램을 거쳐 쓰는 것을 제한하니, 걱정되면 설치하지 않아도 됩니다. " : "설치하지 않아도 ") + "나머지 칸은 그대로 답합니다."
    }

    var body: some View {
        ViewThatFits(in: .vertical) { guide(true); guide(false); ScrollView { guide(false) } }.frame(maxWidth: .infinity, maxHeight: .infinity)          // 좁으면 그림부터 뺀다
    }

    private func guide(_ picture: Bool) -> some View {
        VStack(spacing: 14) {
            if picture { Image(systemName: service.symbol).font(.system(size: 30)).foregroundStyle(service.hue) }
            Text(title).font(.system(size: 13.5, weight: .bold)).foregroundStyle(Color.ink)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(i + 1)").font(.system(size: 11, weight: .bold)).foregroundStyle(service.tint).frame(width: 18, height: 18).background(service.hue.opacity(0.2), in: Circle())
                        Text(s).font(.system(size: 13)).foregroundStyle(Color.ink)
                    }.accessibilityElement(children: .combine)
                }
            }
            if service == .freebuff, let command { CommandBox(command: command) }
            HStack(spacing: 8) {
                if service == .freebuff {
                    if let command { Button("복사하고 터미널 열기") { Handoff.toTerminal(command) } } else { Button("Node.js 페이지 열기") { Browser.open(Self.node) } }
                }
                if let page = service.page { Button(service == .freebuff ? "공식 페이지" : "공식 페이지 열기") { Browser.open(page) } }
            }
            if service == .hermes {
                VStack(spacing: 6) { small("터미널이 편하면 이 명령으로 설치해도 됩니다"); CommandBox(command: Self.hermes) }
            }
            VStack(spacing: 6) {
                small(note)
                small(look == .nothing ? "아직 찾지 못했습니다. 설치가 끝났는지 봐 주세요." : "설치하고 돌아오면 저절로 확인합니다.")
                Button(look == .now ? "확인하는 중…" : "다시 확인") { look = .now; Task { await check(); look = .nothing } }.controlSize(.small).disabled(look == .now)
            }
        }
        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 330).padding(.horizontal, 18).padding(.vertical, picture ? 20 : 8).frame(maxWidth: .infinity)
    }
    private func small(_ s: String) -> some View { Text(s).font(.system(size: 12)).foregroundStyle(Color.inkSoft).multilineTextAlignment(.center) }
}

/// 사람이 터미널에서 실행할 명령. 무엇을 실행하는지 다 보이게, 길면 줄이지 않고 줄을 바꾼다.
struct CommandBox: View {
    let command: String
    @State private var copied = false
    var body: some View {
        HStack(spacing: 4) {
            Text(command).font(.system(size: 12, design: .monospaced)).foregroundStyle(Color.ink).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            IconButton(copied ? "checkmark" : "doc.on.doc", "명령 복사") {
                Handoff.copy(command); copied = true
                Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
            }
        }.padding(.leading, 11).padding(.trailing, 5).padding(.vertical, 5).background(Color.inset, in: RoundedRectangle(cornerRadius: 10))
    }
}
