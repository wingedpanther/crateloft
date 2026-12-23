import SwiftUI
import AppKit

extension Color {
    init(_ light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let v = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
        })
    }
}

enum T {
    static let slate = Color(0x3D4B55, dark: 0x232D33)
    static let slate2 = Color(0x34424B, dark: 0x1C252A)
    static let sideInk = Color(0xE8ECEA, dark: 0xE3E8E6)
    static let sideMute = Color(0xB2BCBF, dark: 0x9AA6AA)
    static let ground = Color(0xF2F3EF, dark: 0x182024)
    static let surface = Color(0xFFFFFF, dark: 0x1F272C)
    static let board = Color(0xD9DFDF, dark: 0x2C383E)
    static let boardInk = Color(0x3D4B55, dark: 0xC7D1D3)
    static let tag = Color(0xE6D39C, dark: 0x4A4128)
    static let tagEdge = Color(0xCDB879, dark: 0x6E6040)
    static let tagInk = Color(0x4E3F14, dark: 0xEEE2BC)
    static let tagMark = Color(0xE6D39C, dark: 0xCDBB84)
    static let tagMarkInk = Color(0x4E3F14, dark: 0x2B2410)
    static let green = Color(0x2E6A57, dark: 0x3F8C72)
    static let greenFill = Color(0x2E6A57, dark: 0x2F7A61)
    static let greenFillHover = Color(0x285D4C, dark: 0x2B735B)
    static let sel = Color(0xE3EBE5, dark: 0x22332C)
    static let ink = Color(0x1F2A30, dark: 0xE4E9E7)
    static let mute = Color(0x58656B, dark: 0x9AA7AB)
    static let line = Color(0xDCE0DC, dark: 0x2D383E)
    static let old = Color(0x85561A, dark: 0xDBA660)
    static let danger = Color(0xA4372C, dark: 0xE3735F)
    static let dangerFill = Color(0xA4372C, dark: 0xB84A38)
    static let checkBorder = Color(0x98A4A7, dark: 0x98A4A7)
    static let chipOn = Color(0x3D4B55, dark: 0xC7D1D3)
    static let chipOnInk = Color(0xFFFFFF, dark: 0x1B2327)
    static let bannerButton = Color(0xFFFFFF, dark: 0x5A4F33)
    static let bannerButtonInk = Color(0x1F2A30, dark: 0xF6ECCB)

    static let scrim = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 0, alpha: 0.4) : NSColor(srgbRed: 31 / 255, green: 42 / 255, blue: 48 / 255, alpha: 0.26)
    })

    static let gutter: CGFloat = 28
    static let rowH: CGFloat = 52
    static let sidebarW: CGFloat = 232

    static func f(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
    static let body = f(13)
    static let small = f(12)
    static let label = f(11, .semibold)

    static let out = Animation.timingCurve(0.33, 1, 0.68, 1, duration: 0.26)
    static let move = Animation.timingCurve(0.65, 0, 0.35, 1, duration: 0.32)
    static let scene = Animation.timingCurve(0.33, 1, 0.68, 1, duration: 0.48)
    static let shadowInk = Color(red: 31 / 255, green: 42 / 255, blue: 48 / 255)

    /// Scene change: out 220 ms with an 8 px drift, in 480 ms with a 14 px rise. Reduce Motion: 180 ms fades.
    static func sceneTransition(_ reduce: Bool) -> AnyTransition {
        if reduce { return .opacity.animation(.easeOut(duration: 0.18)) }
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(y: 14)).animation(.timingCurve(0.33, 1, 0.68, 1, duration: 0.48).delay(0.12)),
            removal: .opacity.combined(with: .offset(y: -8)).animation(.timingCurve(0.65, 0, 0.35, 1, duration: 0.22)))
    }
}
