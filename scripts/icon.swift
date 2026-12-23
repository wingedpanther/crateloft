// Draws Crateloft app icon candidates on a slate tile, in the app's own colours.
//   swift scripts/icon.swift <variant> <out.png>   variant: tag | box | drawer | fold   (1024 x 1024)
// The user chose "box" on 2026-12-23; Resources/AppIcon.icns is built from it.
//   swift scripts/icon.swift sheet <out.png>       all four side by side, for choosing
// Then: sips each size into an .iconset and run iconutil -c icns to make Resources/AppIcon.icns.
import AppKit

func rgb(_ v: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: a)
}
let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
let manila: UInt32 = 0xE6D39C, manilaEdge: UInt32 = 0xCDB879, manilaDark: UInt32 = 0xC9B47A, ink: UInt32 = 0x4E3F14
let paper: UInt32 = 0xF2F3EF, board: UInt32 = 0xD9DFDF, green: UInt32 = 0x2E6A57

func rounded(_ r: CGRect, _ c: CGFloat) -> CGPath { CGPath(roundedRect: r, cornerWidth: c, cornerHeight: c, transform: nil) }

func fill(_ ctx: CGContext, _ p: CGPath, _ c: CGColor, shadow: (CGFloat, CGFloat, CGFloat)? = nil) {
    ctx.saveGState()
    if let s = shadow { ctx.setShadow(offset: CGSize(width: 0, height: -s.0), blur: s.1, color: rgb(0x000000, s.2)) }
    ctx.addPath(p); ctx.setFillColor(c); ctx.fillPath()
    ctx.restoreGState()
}

func stroke(_ ctx: CGContext, _ p: CGPath, _ c: CGColor, _ w: CGFloat) {
    ctx.addPath(p); ctx.setStrokeColor(c); ctx.setLineWidth(w); ctx.setLineJoin(.round); ctx.strokePath()
}

/// The tile every variant sits on: macOS grid, 824 px body.
func tile(_ ctx: CGContext, shelf: Bool) -> CGPath {
    let t = rounded(CGRect(x: 100, y: 100, width: 824, height: 824), 185)
    fill(ctx, t, rgb(0x34424B), shadow: (12, 28, 0.32))
    ctx.saveGState(); ctx.addPath(t); ctx.clip()
    let g = CGGradient(colorsSpace: srgb, colors: [rgb(0x4A5963), rgb(0x2C3840)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(g, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    if shelf {
        ctx.setFillColor(rgb(0x000000, 0.16)); ctx.fill(CGRect(x: 100, y: 100, width: 824, height: 210))
        ctx.setFillColor(rgb(0xFFFFFF, 0.06)); ctx.fill(CGRect(x: 100, y: 308, width: 824, height: 4))
    }
    ctx.restoreGState()
    return t
}

/// A: the storage tag from the Offloaded list.
func drawTag(_ ctx: CGContext) {
    let t = tile(ctx, shelf: true)
    ctx.saveGState()
    ctx.translateBy(x: 512, y: 540); ctx.rotate(by: -0.2)
    let w: CGFloat = 560, h: CGFloat = 330, cut: CGFloat = 110
    let tag = CGMutablePath()
    tag.move(to: CGPoint(x: -w / 2 + cut, y: h / 2))
    tag.addLine(to: CGPoint(x: w / 2 - 28, y: h / 2))
    tag.addQuadCurve(to: CGPoint(x: w / 2, y: h / 2 - 28), control: CGPoint(x: w / 2, y: h / 2))
    tag.addLine(to: CGPoint(x: w / 2, y: -h / 2 + 28))
    tag.addQuadCurve(to: CGPoint(x: w / 2 - 28, y: -h / 2), control: CGPoint(x: w / 2, y: -h / 2))
    tag.addLine(to: CGPoint(x: -w / 2 + cut, y: -h / 2))
    tag.addLine(to: CGPoint(x: -w / 2, y: -h / 2 + cut))
    tag.addLine(to: CGPoint(x: -w / 2, y: h / 2 - cut))
    tag.closeSubpath()
    fill(ctx, tag, rgb(manila), shadow: (14, 24, 0.35))
    stroke(ctx, tag, rgb(manilaEdge), 6)
    let hole = CGRect(x: -w / 2 + 46, y: -46, width: 92, height: 92)
    ctx.setFillColor(rgb(0xF2E6BF)); ctx.fillEllipse(in: hole)
    ctx.setStrokeColor(rgb(manilaEdge)); ctx.setLineWidth(5); ctx.strokeEllipse(in: hole)
    ctx.setFillColor(rgb(0x34424B)); ctx.fillEllipse(in: hole.insetBy(dx: 22, dy: 22))
    ctx.setFillColor(rgb(ink, 0.85)); ctx.fill(CGRect(x: -40, y: 38, width: 230, height: 34))
    ctx.setFillColor(rgb(ink, 0.35)); ctx.fill(CGRect(x: -40, y: -24, width: 270, height: 14)); ctx.fill(CGRect(x: -40, y: -64, width: 190, height: 14))
    ctx.restoreGState()
    ctx.saveGState(); ctx.addPath(t); ctx.clip()
    let s = CGMutablePath()
    s.move(to: CGPoint(x: 512 + cos(-0.2) * (-w / 2 + 92), y: 540 + sin(-0.2) * (-w / 2 + 92)))
    s.addCurve(to: CGPoint(x: 120, y: 820), control1: CGPoint(x: 170, y: 700), control2: CGPoint(x: 260, y: 860))
    ctx.addPath(s); ctx.setStrokeColor(rgb(board, 0.9)); ctx.setLineWidth(9); ctx.setLineCap(.round); ctx.strokePath()
    ctx.restoreGState()
}

/// B: an archive box, lid lifted, an app going in.
func drawBox(_ ctx: CGContext) {
    _ = tile(ctx, shelf: true)
    // App tile dropping in, behind the box front.
    ctx.saveGState()
    ctx.translateBy(x: 540, y: 600); ctx.rotate(by: 0.12)
    let app = rounded(CGRect(x: -120, y: -120, width: 240, height: 240), 54)
    fill(ctx, app, rgb(paper), shadow: (8, 18, 0.3))
    fill(ctx, rounded(CGRect(x: -62, y: -62, width: 124, height: 124), 30), rgb(green))
    ctx.restoreGState()
    // Box body.
    let body = rounded(CGRect(x: 250, y: 250, width: 524, height: 330), 22)
    fill(ctx, body, rgb(manila), shadow: (16, 26, 0.38))
    stroke(ctx, body, rgb(manilaEdge), 6)
    // Hand hole and label plate.
    fill(ctx, rounded(CGRect(x: 452, y: 500, width: 120, height: 30), 15), rgb(0x34424B, 0.85))
    let plate = rounded(CGRect(x: 380, y: 320, width: 264, height: 130), 12)
    fill(ctx, plate, rgb(0xF2E6BF)); stroke(ctx, plate, rgb(manilaEdge), 4)
    ctx.setFillColor(rgb(ink, 0.85)); ctx.fill(CGRect(x: 412, y: 392, width: 150, height: 26))
    ctx.setFillColor(rgb(ink, 0.35)); ctx.fill(CGRect(x: 412, y: 352, width: 200, height: 12))
    // Lid, lifted and tipped back.
    ctx.saveGState()
    ctx.translateBy(x: 512, y: 640); ctx.rotate(by: 0.16)
    let lid = rounded(CGRect(x: -290, y: -10, width: 580, height: 96), 20)
    fill(ctx, lid, rgb(manilaDark), shadow: (10, 20, 0.3))
    stroke(ctx, lid, rgb(manilaEdge), 6)
    ctx.restoreGState()
}

/// C: a filing drawer, pulled open, a tag tab standing up inside.
func drawDrawer(_ ctx: CGContext) {
    _ = tile(ctx, shelf: false)
    // Cabinet.
    let cab = rounded(CGRect(x: 230, y: 180, width: 564, height: 600), 34)
    fill(ctx, cab, rgb(0x5B6B75), shadow: (14, 26, 0.35))
    // Upper drawer, closed.
    let upper = rounded(CGRect(x: 262, y: 560, width: 500, height: 190), 22)
    fill(ctx, upper, rgb(0x6C7C86))
    fill(ctx, rounded(CGRect(x: 452, y: 640, width: 120, height: 26), 13), rgb(board))
    // Lower drawer, open: inside, then tabs, then the front lower down.
    fill(ctx, rounded(CGRect(x: 262, y: 300, width: 500, height: 230), 18), rgb(0x24303A))
    let tab = CGMutablePath()
    tab.addPath(rounded(CGRect(x: 330, y: 340, width: 300, height: 196), 18))
    fill(ctx, tab, rgb(manila), shadow: (6, 14, 0.3))
    stroke(ctx, tab, rgb(manilaEdge), 5)
    fill(ctx, rounded(CGRect(x: 370, y: 486, width: 140, height: 22), 6), rgb(ink, 0.8))
    fill(ctx, rounded(CGRect(x: 600, y: 330, width: 120, height: 180), 14), rgb(board, 0.85))
    let front = rounded(CGRect(x: 240, y: 150, width: 544, height: 220), 24)
    fill(ctx, front, rgb(0x7A8A93), shadow: (12, 22, 0.35))
    let label = rounded(CGRect(x: 432, y: 280, width: 160, height: 56), 8)
    fill(ctx, label, rgb(manila)); stroke(ctx, label, rgb(manilaEdge), 4)
    fill(ctx, rounded(CGRect(x: 452, y: 204, width: 120, height: 30), 15), rgb(board))
}

/// D: an app tile, tucked in under a folded manila sheet.
func drawFold(_ ctx: CGContext) {
    _ = tile(ctx, shelf: false)
    let app = rounded(CGRect(x: 262, y: 300, width: 500, height: 500), 112)
    fill(ctx, app, rgb(paper), shadow: (12, 26, 0.32))
    fill(ctx, rounded(CGRect(x: 412, y: 520, width: 200, height: 200), 48), rgb(green))
    // The sheet covers the lower part and folds back over at the top edge.
    let sheet = CGMutablePath()
    sheet.move(to: CGPoint(x: 100, y: 574))
    sheet.addLine(to: CGPoint(x: 924, y: 456))
    sheet.addLine(to: CGPoint(x: 924, y: 100))
    sheet.addLine(to: CGPoint(x: 100, y: 100))
    sheet.closeSubpath()
    ctx.saveGState()
    ctx.addPath(rounded(CGRect(x: 100, y: 100, width: 824, height: 824), 185)); ctx.clip()
    fill(ctx, sheet, rgb(manila), shadow: (-6, 22, 0.35))
    let turn = CGMutablePath()
    turn.move(to: CGPoint(x: 100, y: 574))
    turn.addLine(to: CGPoint(x: 924, y: 456))
    turn.addLine(to: CGPoint(x: 924, y: 386))
    turn.addLine(to: CGPoint(x: 100, y: 494))
    turn.closeSubpath()
    fill(ctx, turn, rgb(manilaDark))
    stroke(ctx, turn, rgb(manilaEdge), 5)
    ctx.restoreGState()
}

func render(_ variant: String, size: Int = 1024) -> CGImage {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    switch variant {
    case "box": drawBox(ctx)
    case "drawer": drawDrawer(ctx)
    case "fold": drawFold(ctx)
    default: drawTag(ctx)
    }
    return ctx.makeImage()!
}

func save(_ img: CGImage, _ out: String) {
    try! NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
    print("wrote \(out)")
}

let args = Array(CommandLine.arguments.dropFirst())
let variant = args.first ?? "tag", out = args.count > 1 ? args[1] : "icon.png"
if variant == "sheet" {
    // Four candidates at 512 px, plus each at Dock (128) and Finder-list (32) sizes, on light and dark grounds.
    let names = [("tag", "A  Storage tag"), ("box", "B  Archive box"), ("drawer", "C  Filing drawer"), ("fold", "D  Tucked in")]
    let W = 2320, H = 880
    let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(rgb(0xF2F3EF)); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
    ctx.setFillColor(rgb(0x182024)); ctx.fill(CGRect(x: 0, y: 0, width: W, height: 220))
    for (i, (v, label)) in names.enumerated() {
        let x = 40 + i * 570
        ctx.draw(render(v, size: 512), in: CGRect(x: x, y: 250, width: 512, height: 512))
        ctx.draw(render(v, size: 256), in: CGRect(x: x + 60, y: 46, width: 128, height: 128))
        ctx.draw(render(v, size: 64), in: CGRect(x: x + 260, y: 94, width: 32, height: 32))
        let nsctx = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = nsctx
        NSAttributedString(string: label, attributes: [.font: NSFont.systemFont(ofSize: 34, weight: .semibold), .foregroundColor: NSColor(cgColor: rgb(0x1F2A30))!])
            .draw(at: CGPoint(x: x + 40, y: 800))
        NSGraphicsContext.restoreGraphicsState()
    }
    save(ctx.makeImage()!, out)
} else {
    save(render(variant), out)
}
