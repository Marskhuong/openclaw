import SwiftUI
import UIKit

/// Kind colours on the Inbox row icon (Poseidon brief 0101-0917): link purple, photo green, audio orange, note blue.
/// Light mode uses the reference palette; dark mode uses matching lighter tones (contrast 7:1 or more).
/// The symbol shape and the kind label still tell the kinds apart without colour.
struct InboxKindColors: Equatable {
    let background: Color
    let foreground: Color

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1)
        })
    }

    /// nil for a kind without its own colour (file): the row keeps the neutral icon.
    static func forKind(_ kind: String) -> InboxKindColors? {
        switch kind {
        case "link":
            InboxKindColors(
                background: self.adaptive(light: 0xEEEBFC, dark: 0x2D2766),
                foreground: self.adaptive(light: 0x5140B0, dark: 0xC4BAFF))
        case "photo":
            InboxKindColors(
                background: self.adaptive(light: 0xE5F4EC, dark: 0x15402F),
                foreground: self.adaptive(light: 0x1C7557, dark: 0x8FDDB8))
        case "audio":
            InboxKindColors(
                background: self.adaptive(light: 0xFFF0DE, dark: 0x48321A),
                foreground: self.adaptive(light: 0x8A4E14, dark: 0xF5BE80))
        case "note":
            InboxKindColors(
                background: self.adaptive(light: 0xE7EFFF, dark: 0x1B3556),
                foreground: self.adaptive(light: 0x225F9C, dark: 0x9CC8F7))
        default:
            nil
        }
    }
}

extension View {
    /// The Inbox row's icon tile, coloured by kind.
    func inboxKindTile(_ kind: String) -> some View {
        let colors = InboxKindColors.forKind(kind)
        return self
            .foregroundStyle(colors?.foreground ?? Color.primary)
            .frame(width: 34, height: 34)
            .background(colors?.background ?? OpenClawBrand.surfaceMuted, in: RoundedRectangle(cornerRadius: 10))
    }
}
