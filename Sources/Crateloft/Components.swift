import SwiftUI
import AppKit
import CrateloftKit

enum ButtonKind { case plain, primary, quiet, danger, onTag }

struct CrateloftButton: ButtonStyle {
    var kind: ButtonKind = .plain
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false

    func makeBody(configuration c: Configuration) -> some View {
        let (bg, fg, border): (Color, Color, Color) = {
            switch kind {
            case .plain: return (hover ? T.sel : T.surface, T.ink, T.line)
            case .primary: return (hover ? T.greenFillHover : T.greenFill, .white, hover ? T.greenFillHover : T.greenFill)
            case .quiet: return (hover ? T.board : .clear, hover ? T.ink : T.mute, .clear)
            case .danger: return (T.dangerFill, .white, T.dangerFill)
            case .onTag: return (T.bannerButton, T.bannerButtonInk, Color(red: 78 / 255, green: 63 / 255, blue: 20 / 255).opacity(0.25))
            }
        }()
        return c.label
            .font(T.f(13, .semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, 14)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 7).fill(bg))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(border, lineWidth: 1))
            .opacity(enabled ? 1 : 0.45)
            .scaleEffect(c.isPressed && enabled ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: c.isPressed)
            .onHover { hover = enabled && $0 }
            .contentShape(Rectangle())
    }
}

extension View {
    func crateloftButton(_ k: ButtonKind = .plain) -> some View { buttonStyle(CrateloftButton(kind: k)) }
}

struct Checkbox: View {
    var on: Bool
    var locked = false
    var body: some View {
        RoundedRectangle(cornerRadius: 5)
            .fill(on ? (locked ? T.mute.opacity(0.5) : T.green) : T.surface)
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(on ? .clear : T.checkBorder, lineWidth: 1.5))
            .overlay {
                if on {
                    Path { p in p.move(to: CGPoint(x: 4.5, y: 9.5)); p.addLine(to: CGPoint(x: 7.5, y: 12.5)); p.addLine(to: CGPoint(x: 13.5, y: 5.5)) }
                        .trim(from: 0, to: on ? 1 : 0)
                        .stroke(.white, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
            }
            .frame(width: 18, height: 18)
            .opacity(locked && !on ? 0.4 : 1)
            .animation(.easeOut(duration: 0.14), value: on)
    }
}

struct Badge: View {
    var text: String
    var body: some View {
        Text(text).font(T.f(11)).foregroundStyle(T.boardInk)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4).fill(T.board))
    }
}

struct StorageTag: View {
    var number: Int
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(T.ground).overlay(Circle().strokeBorder(T.tagEdge, lineWidth: 1)).frame(width: 6, height: 6)
            Text(Fmt.tag(number)).font(T.f(11, .semibold)).monospacedDigit()
        }
        .foregroundStyle(T.tagInk)
        .padding(.horizontal, 7).padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: 4).fill(T.tag))
    }
}

struct Chip: View {
    var title: String
    var count: Int?
    var on: Bool
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                if let count { Text("\(count)").font(T.f(11.5)).opacity(0.7).monospacedDigit() }
            }
            .font(T.f(13))
            .foregroundStyle(on ? T.chipOnInk : T.ink)
            .padding(.horizontal, 12).frame(height: 28)
            .background(Capsule().fill(on ? T.chipOn : T.surface))
            .overlay(Capsule().strokeBorder(on ? .clear : T.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.14), value: on)
    }
}

struct AppIcon: View {
    var path: String
    var id: String?
    var size: CGFloat = 32
    var dim = false
    init(path: String, id: String? = nil, size: CGFloat = 32, dim: Bool = false) { self.path = path; self.id = id; self.size = size; self.dim = dim }
    var body: some View {
        Image(nsImage: IconCache.shared.icon(path, id: id))
            .resizable().interpolation(.high)
            .frame(width: size, height: size)
            .saturation(dim ? 0 : 1)
            .opacity(dim ? 0.55 : 1)
    }
}

@MainActor final class IconCache {
    static let shared = IconCache()
    private var cache: [String: NSImage] = [:]
    static var folder: String { Library.folder + "/Icons" }

    func icon(_ path: String, id: String? = nil) -> NSImage {
        if let i = cache[path] { return i }
        let i: NSImage
        if FileManager.default.fileExists(atPath: path) { i = NSWorkspace.shared.icon(forFile: path) }
        else if let id, let saved = NSImage(contentsOfFile: "\(Self.folder)/\(id).png") { i = saved }
        else { return NSWorkspace.shared.icon(for: .applicationBundle) }
        cache[path] = i
        return i
    }

    /// Keeps a copy of an app's icon, so Offloaded and History can show it once the app is gone.
    func save(_ path: String, id: String) {
        let img = icon(path)
        img.size = NSSize(width: 64, height: 64)
        guard let tiff = img.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
        try? png.write(to: URL(fileURLWithPath: "\(Self.folder)/\(id).png"))
    }
    func remember(_ path: String) { _ = icon(path) }
    func forget(_ path: String) { cache[path] = nil }
}

struct ProgressLine: View {
    var value: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(T.board)
                Capsule().fill(T.green).frame(width: max(4, g.size.width * value))
            }
        }
        .frame(height: 4)
    }
}

struct ColumnGrid: Layout {
    enum Col { case fixed(CGFloat), flex(CGFloat, min: CGFloat) }
    var cols: [Col]
    var gap: CGFloat = 8

    func widths(_ total: CGFloat) -> [CGFloat] {
        let fixed = cols.reduce(0) { if case .fixed(let w) = $1 { return $0 + w }; return $0 } + gap * CGFloat(cols.count - 1)
        let flexSum = cols.reduce(0) { if case .flex(let f, _) = $1 { return $0 + f }; return $0 }
        let free = max(0, total - fixed)
        return cols.map {
            switch $0 { case .fixed(let w): return w; case .flex(let f, let m): return max(m, free * f / flexSum) }
        }
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 900
        let ws = widths(w)
        let h = subviews.indices.map { subviews[$0].sizeThatFits(ProposedViewSize(width: ws[min($0, ws.count - 1)], height: nil)).height }.max() ?? 0
        return CGSize(width: w, height: h)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let ws = widths(b.width)
        var x = b.minX
        for (i, s) in subviews.enumerated() where i < ws.count {
            s.place(at: CGPoint(x: x, y: b.midY), anchor: .leading, proposal: ProposedViewSize(width: ws[i], height: b.height))
            x += ws[i] + gap
        }
    }
}

extension ColumnGrid {
    static var apps: ColumnGrid { ColumnGrid(cols: [.fixed(40), .flex(2.3, min: 250), .flex(1, min: 90), .flex(1, min: 110), .fixed(168), .fixed(92)]) }
    static var offloaded: ColumnGrid { ColumnGrid(cols: [.fixed(40), .flex(2.3, min: 250), .flex(1, min: 90), .flex(1, min: 110), .fixed(168), .fixed(92), .fixed(176)]) }
}
