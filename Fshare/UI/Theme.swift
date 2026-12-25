import SwiftUI

// The colours of the web page (../fshare-web/index.html), which has one theme only: light.
extension Color {
    static let brand = Color(hex: 0x2364E8)
    static let ink = Color(hex: 0x172942)
    static let muted = Color(hex: 0x61728A)
    static let sky = Color(hex: 0xE6F0FC)
    static let own = Color(hex: 0xD0E5FF)
    static let ownMuted = Color(hex: 0x49617F)
    static let field = Color(hex: 0xF3F6FA)
    static let danger = Color(hex: 0xC92D44)

    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

/// A Lucide icon (tools/make_icons.py).
struct Icon: View {
    let name: String
    let size: CGFloat

    init(_ name: String, size: CGFloat = 21) {
        self.name = name
        self.size = size
    }

    var body: some View { Image(name).resizable().frame(width: size, height: size).accessibilityHidden(true) }
}

struct IconButton: View {
    let icon: String
    let label: String
    var tint = Color.muted
    var back = Color.clear
    let action: () -> Void

    var body: some View {
        Button(action: action) { Icon(icon, size: 20).foregroundStyle(tint).frame(width: 40, height: 40).background(back, in: .circle).frame(width: 44, height: 44).contentShape(.rect) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }
}

/// The look of a round button with words.
struct Pill: View {
    let text: String
    var icon: String?
    var back = Color.brand
    var ink = Color.white

    var body: some View {
        HStack(spacing: 6) {
            if let icon { Icon(icon, size: 18) }
            Text(verbatim: text).font(.subheadline.weight(.semibold)).lineLimit(1)
        }
        .foregroundStyle(ink).padding(.horizontal, 16).frame(minHeight: 44).background(back, in: .capsule).contentShape(.capsule)
    }
}

/// The square with the icon of a file's kind.
struct Tile: View {
    let kind: Kind
    let own: Bool

    var body: some View {
        let (icon, ink, back): (String, UInt32, UInt32) = switch kind {
        case .video: ("video", 0x7943C9, 0xF0E6FF)
        case .pdf: ("file-text", 0xD64452, 0xFFEAEB)
        case .audio: ("music", 0xBA560C, 0xFFEDD5)
        case .image: ("image", 0x087963, 0xDAF6EE)
        case .text, .other: ("file-text", 0x2364E8, own ? 0xF3F8FF : 0xE9F2FF)
        }
        Icon(icon, size: 22).foregroundStyle(Color(hex: ink)).frame(width: 38, height: 38).background(Color(hex: back), in: .rect(cornerRadius: 12))
    }
}
