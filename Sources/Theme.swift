import SwiftUI
import AppKit

// The look: one purple accent, a warm paper ground in light mode and near-black in dark. Status colours stay
// orange and red; green stays for "ok" dots; purple never means a status.
func dyn(_ light: UInt32, _ dark: UInt32) -> Color {
    func ns(_ h: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((h >> 16) & 255) / 255, green: CGFloat((h >> 8) & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
    }
    return Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? ns(dark) : ns(light)
    })
}

enum Theme {
    static let accent = Color(red: 0x77 / 255, green: 0x6B / 255, blue: 0xCE / 255)          // purple: fills and rings
    static let paper = dyn(0xFAF7F0, 0x1A1A19)                                                // popover ground
    // Text-sized purple: the accent is 4.4:1 on the paper (just under AA for small text), so text uses a darker
    // purple in light and a lavender in dark (both above 7:1).
    static let accentText = dyn((0x3C << 16) | (0x37 << 8) | 0x76, 0xACA4E1)  // bytes 3C 37 76
    static let tint = dyn(0xE9E5F7, 0x2B2840)                                                  // lavender wash: ring tracks, hover
    static let sparkFill = accent.opacity(0.22)
    static let header = dyn(0x5A5A52, 0xA6A69E)                                                // small-caps headers, AA on both grounds
}
