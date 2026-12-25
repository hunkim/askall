import SwiftUI

/// 색과 이름표. 아이콘(Design/icon.swift)과 같은 남색 바탕에 서비스마다 한 가지 색을 쓴다.
extension Color {
    init(_ light: Int, _ dark: Int) {
        func c(_ h: Int) -> NSColor {
            NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
        }
        self.init(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? c(dark) : c(light) })
    }
    static let ink = Color(0x1D2848, 0xEEF2FC)
    static let inkSoft = Color(0x5A6684, 0x9CA8C8)
    static let onInk = Color(0xFFFFFF, 0x131B31)
    static let canvasTop = Color(0xF3F6FC, 0x1C2644), canvasBottom = Color(0xE4EAF5, 0x0C1122)
    static let card = Color(0xFFFFFF, 0x172038)
    static let inset = Color(0xF2F5FB, 0x202B49)
    static let hairline = Color(0xD6DEED, 0x2D3959)
    static let danger = Color(0xC4322B, 0xFF8A80)
}

enum Service: Int, CaseIterable {
    case solar, hermes, daum, freebuff
    var name: String { ["SolarWorks", "Hermes", "Daum AI", "Freebuff"][rawValue] }
    var symbol: String { ["sun.max.fill", "bird.fill", "text.bubble.fill", "terminal.fill"][rawValue] }
    /// 이름표. 밝고 어두운 화면에서 같다.
    var hue: Color { [Color(0xFFC247, 0xFFC247), Color(0x3FDCC0, 0x3FDCC0), Color(0x7DB1FF, 0x7DB1FF), Color(0xC9A6FF, 0xC9A6FF)][rawValue] }
    /// 카드 위의 글자와 버튼
    var tint: Color { [Color(0xB86A00, 0xFFC247), Color(0x0A7F70, 0x3FDCC0), Color(0x2A62F5, 0x7DB1FF), Color(0x7A3FE0, 0xC9A6FF)][rawValue] }
    /// 아직 묻지 않았을 때 칸 가운데에 보이는 말
    var hint: String {
        ["브라우저, 터미널, 문서 도구를 써서 답합니다", "내 Hermes 설정과 도구 그대로 답합니다", "ai.daum.net이 답합니다", "내 컴퓨터에 설치된 freebuff가 답합니다"][rawValue]
    }
    /// 프로그램을 받는 공식 페이지. 파일 이름은 바뀔 수 있어 파일로 바로 잇지 않는다.
    var page: URL? {
        ["https://release.solarwork.dev/#download", "https://hermesagent.com/desktop", "", "https://freebuff.com/docs/install"].map(URL.init(string:))[rawValue]
    }
    /// 웹 화면에 넣을 아이콘. 다른 칸의 빈 화면에 보이는 것과 같은 그림이다.
    @MainActor var symbolData: String {
        let r = ImageRenderer(content: Image(systemName: symbol).font(.system(size: 30)).foregroundStyle(hue)); r.scale = 2
        guard let i = r.cgImage, let d = NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:]) else { return "" }
        return "data:image/png;base64," + d.base64EncodedString()
    }
}
