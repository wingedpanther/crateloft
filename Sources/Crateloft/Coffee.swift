import SwiftUI
import AppKit
import CoreImage

/// Buy me a coffee, with a QR code for paying from a phone.
struct CoffeeView: View {
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Buy me a coffee").font(T.f(20, .semibold))
            Text("Crateloft is free, with no ads and no account. If it saved you some space, you can chip in.")
                .font(T.body).foregroundStyle(T.mute).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            VStack(spacing: 12) {
                if let qr = Coffee.qr {
                    Image(nsImage: qr).interpolation(.none).resizable()
                        .frame(width: 184, height: 184)
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 12).fill(.white))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(T.line))
                        .accessibilityLabel("QR code for \(Coffee.display)")
                }
                Text("Scan with your phone's camera, or go to")
                    .font(T.small).foregroundStyle(T.mute)
                Text(Coffee.display).font(T.f(15, .semibold)).textSelection(.enabled)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 22)
            HStack(spacing: 8) {
                Button(copied ? "Copied" : "Copy link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(Links.coffee.absoluteString, forType: .string)
                    copied = true
                }.crateloftButton(.quiet)
                Spacer()
                Button("Open in browser") { NSWorkspace.shared.open(Links.coffee) }
                    .crateloftButton(.primary).keyboardShortcut(.defaultAction)
            }
            .padding(.top, 24)
        }
        .padding(28)
        .frame(width: 380)
        .background(T.ground)
        .foregroundStyle(T.ink)
    }
}

enum Coffee {
    static let windowID = "coffee"
    static var display: String { Links.coffee.host.map { $0 + Links.coffee.path } ?? Links.coffee.absoluteString }

    /// Black on white at whole pixels, so phones read it in dark mode too.
    @MainActor static let qr: NSImage? = {
        guard let f = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        f.setValue(Data(Links.coffee.absoluteString.utf8), forKey: "inputMessage")
        f.setValue("M", forKey: "inputCorrectionLevel")
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)) else { return nil }
        let rep = NSCIImageRep(ciImage: out)
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        return img
    }()
}

/// Opens the coffee window from menus and views.
struct CoffeeButton<Label: View>: View {
    @Environment(\.openWindow) private var openWindow
    @ViewBuilder var label: () -> Label
    var body: some View {
        Button { openWindow(id: Coffee.windowID) } label: { label() }
    }
}
