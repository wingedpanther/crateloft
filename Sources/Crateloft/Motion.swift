import SwiftUI
import AppKit
import CrateloftKit

/// The app icon is the one thing that travels. Values come from DESIGN.md › Motion.
@MainActor @Observable
final class Flights {
    struct Pose { var x = 0.0, y = 0.0, scale = 1.0, opacity = 1.0, lift = 0.0 }

    struct Carrier: Identifiable {
        let id = UUID()
        let icon: String
        let from: CGRect
        let to: CGRect
        let start: Date
        let timeline: KeyframeTimeline<Pose>
        var total: Double { timeline.duration }
    }

    var carriers: [Carrier] = []
    /// Carriers flying outside the window, in the screen panel's space.
    var screenCarriers: [Carrier] = []
    /// The user's setting: show flights even when macOS has Reduce Motion on.
    var ignoreReduceMotion = false
    /// Row icons already carried away.
    var flown: Set<String> = []
    /// Row icons hidden until their carrier lands.
    var arriving: Set<String> = []
    var bumps: [Screen: Int] = [:]
    /// Icon frames in the "root" space: "apps/<id>", "off/<id>", "hist/<id>".
    @ObservationIgnored var rows: [String: CGRect] = [:]
    @ObservationIgnored var nav: [Screen: CGRect] = [:]
    @ObservationIgnored var list: CGRect = .zero

    /// CRATELOFT_FULL_MOTION=1 lets captures show flights on a Mac with Reduce Motion on.
    var reduceMotion: Bool {
        ProcessInfo.processInfo.environment["CRATELOFT_FULL_MOTION"] == nil && !ignoreReduceMotion && NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    static let out = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.33, y: 1), endControlPoint: UnitPoint(x: 0.68, y: 1))
    static let move = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.65, y: 0), endControlPoint: UnitPoint(x: 0.35, y: 1))
    static let ease = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.32, y: 0), endControlPoint: UnitPoint(x: 0.67, y: 0))
    static let drop = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.5, y: 0.05), endControlPoint: UnitPoint(x: 0.75, y: 0.4))
    static let bump = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.34, y: 1.4), endControlPoint: UnitPoint(x: 0.64, y: 1))

    static func flightTime(_ a: CGRect, _ b: CGRect) -> Double {
        min(0.6, max(0.42, 0.38 + hypot(b.midX - a.midX, b.midY - a.midY) * 0.00016))
    }

    /// Outbound: lift 100 ms, fly, then shrink into the target over 120 ms.
    /// Rising flights bend with x on MOVE and y on OUT. Falling ones (into the Trash) glide, then drop.
    static func outbound(_ flight: Double, toScale: Double, falling: Bool = false) -> KeyframeTimeline<Pose> {
        KeyframeTimeline(initialValue: Pose()) {
            KeyframeTrack(\.x) { LinearKeyframe(0, duration: 0.1); LinearKeyframe(1, duration: flight, timingCurve: falling ? out : move) }
            KeyframeTrack(\.y) { LinearKeyframe(0, duration: 0.1); LinearKeyframe(1, duration: flight, timingCurve: falling ? drop : out) }
            KeyframeTrack(\.scale) {
                LinearKeyframe(1.08, duration: 0.1, timingCurve: out)
                LinearKeyframe(toScale * 0.62, duration: flight, timingCurve: move)
                LinearKeyframe(toScale * 0.38, duration: 0.12, timingCurve: ease)
            }
            KeyframeTrack(\.opacity) { LinearKeyframe(1, duration: 0.1 + flight); LinearKeyframe(0, duration: 0.12, timingCurve: ease) }
            KeyframeTrack(\.lift) { LinearKeyframe(1, duration: 0.1, timingCurve: out); LinearKeyframe(1, duration: flight); LinearKeyframe(0, duration: 0.12) }
        }
    }

    /// Return: grow from .55 to 1.06 along the path, settle at 1.
    static func inbound(_ flight: Double) -> KeyframeTimeline<Pose> {
        KeyframeTimeline(initialValue: Pose(scale: 0.55, opacity: 0, lift: 1)) {
            KeyframeTrack(\.x) { LinearKeyframe(1, duration: flight, timingCurve: move) }
            KeyframeTrack(\.y) { LinearKeyframe(1, duration: flight, timingCurve: out) }
            KeyframeTrack(\.scale) { LinearKeyframe(1.06, duration: flight, timingCurve: out); LinearKeyframe(1, duration: 0.12, timingCurve: ease) }
            KeyframeTrack(\.opacity) { LinearKeyframe(1, duration: 0.12, timingCurve: out); LinearKeyframe(1, duration: flight) }
            KeyframeTrack(\.lift) { LinearKeyframe(1, duration: flight); LinearKeyframe(0, duration: 0.12) }
        }
    }

    func bump(_ s: Screen) { bumps[s, default: 0] += 1 }

    /// Carries a finished row's icon to the sidebar item it now lives under.
    func launch(_ a: AppInfo, to target: Screen) {
        let key = "apps/" + a.bundleID
        if target == .history, !reduceMotion, screenCarriers.count < 8, let from = rows[key], list.intersects(from),
           let trash = DockTrash.rect(), let screen = ScreenLayer.shared(trash), let src = ScreenLayer.toScreen(from) {
            flown.insert(a.bundleID)
            rows[key] = nil
            let layer = ScreenLayer.shared
            let f = layer.local(src, screen), t = layer.local(trash, screen)
            layer.show(on: screen, flights: self)
            let c = Carrier(icon: a.path, from: f, to: t, start: Date(),
                            timeline: Self.outbound(Self.flightTime(f, t), toScale: t.width / max(f.width, 1), falling: true))
            screenCarriers.append(c)
            Task {
                try? await Task.sleep(for: .seconds(c.total))
                screenCarriers.removeAll { $0.id == c.id }
                layer.hideIfIdle(self)
            }
            return
        }
        guard !reduceMotion, carriers.count < 8, let from = rows[key], list.intersects(from), let to = nav[target] else {
            withAnimation(.timingCurve(0.33, 1, 0.68, 1, duration: 0.16)) { _ = flown.insert(a.bundleID) }
            Task { try? await Task.sleep(for: .milliseconds(160)); bump(target) }
            return
        }
        flown.insert(a.bundleID)
        rows[key] = nil
        fly(Carrier(icon: a.path, from: from, to: to, start: Date(),
                    timeline: Self.outbound(Self.flightTime(from, to), toScale: to.width / max(from.width, 1)))) { [weak self] in self?.bump(target) }
    }

    /// Brings a restored app's icon back: into its row when the list is showing, else into the Apps item.
    func bringBack(_ a: AppInfo, from: Screen, toList: Bool) {
        let id = a.bundleID
        if reduceMotion || carriers.count >= 8 {
            withAnimation(.easeOut(duration: 0.18)) { _ = arriving.remove(id) }
            if !toList { bump(.apps) }
            return
        }
        if toList {
            rows["apps/" + id] = nil
            Task {
                // Wait for the new row to lay out.
                try? await Task.sleep(for: .milliseconds(80))
                if from == .history, let dest = rows["apps/" + id], list.intersects(dest), let trash = DockTrash.rect(),
                   let screen = ScreenLayer.shared(trash), let d = ScreenLayer.toScreen(dest) {
                    let layer = ScreenLayer.shared
                    let s = layer.local(trash, screen), t = layer.local(d, screen)
                    let start = CGRect(x: s.midX - t.width / 2, y: s.midY - t.height / 2, width: t.width, height: t.height)
                    layer.show(on: screen, flights: self)
                    let c = Carrier(icon: a.path, from: start, to: t, start: Date(), timeline: Self.inbound(Self.flightTime(start, t)))
                    screenCarriers.append(c)
                    try? await Task.sleep(for: .seconds(c.total))
                    screenCarriers.removeAll { $0.id == c.id }
                    arriving.remove(id)
                    layer.hideIfIdle(self)
                    return
                }
                guard let dest = rows["apps/" + id], list.intersects(dest), let src = nav[from] else {
                    withAnimation(.easeOut(duration: 0.18)) { _ = arriving.remove(id) }
                    return
                }
                let start = CGRect(x: src.midX - dest.width / 2, y: src.midY - dest.height / 2, width: dest.width, height: dest.height)
                fly(Carrier(icon: a.path, from: start, to: dest, start: Date(), timeline: Self.inbound(Self.flightTime(start, dest)))) { [weak self] in
                    self?.arriving.remove(id)
                }
            }
        } else {
            arriving.remove(id)
            let prefix = from == .offloaded ? "off/" : "hist/"
            guard let src = rows[prefix + id], let dest = nav[.apps] else { bump(.apps); return }
            fly(Carrier(icon: a.path, from: src, to: dest, start: Date(),
                        timeline: Self.outbound(Self.flightTime(src, dest), toScale: dest.width / max(src.width, 1)))) { [weak self] in self?.bump(.apps) }
        }
    }

    private func fly(_ c: Carrier, landed: @escaping @MainActor () -> Void) {
        carriers.append(c)
        Task {
            try? await Task.sleep(for: .seconds(c.total))
            carriers.removeAll { $0.id == c.id }
            landed()
        }
    }
}

struct FlightLayer: View {
    @Environment(AppModel.self) private var m

    var body: some View {
        ZStack {
            ForEach(m.flights.carriers) { c in
                TimelineView(.animation) { ctx in
                    let t = ctx.date.timeIntervalSince(c.start)
                    let p = c.timeline.value(time: max(0, t))
                    AppIcon(path: c.icon, size: c.from.width)
                        .scaleEffect(p.scale)
                        .shadow(color: T.shadowInk.opacity(0.18 + 0.1 * p.lift), radius: 1 + 10 * p.lift, y: 1 + 9 * p.lift)
                        .opacity(p.opacity)
                        .position(x: c.from.midX + (c.to.midX - c.from.midX) * p.x, y: c.from.midY + (c.to.midY - c.from.midY) * p.y)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

extension View {
    /// Records this view's frame for carriers. Writes skip observation, so layout doesn't churn.
    func flightFrame(_ key: String, _ f: Flights) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .named("root")) } action: { f.rows[key] = $0 }
    }

    func navFrame(_ s: Screen, _ f: Flights) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .named("root")) } action: { f.nav[s] = $0 }
    }

    /// Sidebar target bump: 1 to 1.2 at 40%, back to 1, over 280 ms.
    func bump(_ trigger: Int) -> some View {
        keyframeAnimator(initialValue: 1.0, trigger: trigger) { v, s in v.scaleEffect(s) } keyframes: { _ in
            LinearKeyframe(1.2, duration: 0.112, timingCurve: Flights.bump)
            LinearKeyframe(1.0, duration: 0.168, timingCurve: Flights.out)
        }
    }
}

/// A count that ticks: 150 ms fade with a 4 px rise. Text never scales.
struct TickText: View {
    var value: String
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        ZStack {
            Text(value).id(value)
                .transition(reduce ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(y: 4)), removal: .opacity))
        }
        .animation(reduce ? .easeOut(duration: 0.18) : .timingCurve(0.33, 1, 0.68, 1, duration: 0.15), value: value)
    }
}

struct ToastView: View {
    var toast: Toast
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(T.tagMark)
            Text(toast.text).font(T.f(13, .medium)).foregroundStyle(T.sideInk)
        }
        .padding(.horizontal, 14).frame(height: 34)
        .background(Capsule().fill(T.slate))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.08)))
        .shadow(color: T.shadowInk.opacity(0.22), radius: 10, y: 6)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

// MARK: flights outside the window

/// Finds the Dock's Trash on screen, in Cocoa coordinates (origin bottom-left of the main display).
/// Uses Accessibility when Crateloft already has it, never asking; otherwise estimates from the Dock's settings.
enum DockTrash {
    static func rect() -> CGRect? { (AXIsProcessTrusted() ? viaAccessibility() : nil) ?? estimate() }

    static func viaAccessibility() -> CGRect? {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier,
              let primary = NSScreen.screens.first else { return nil }
        func kids(_ e: AXUIElement) -> [AXUIElement] {
            var v: CFTypeRef?
            AXUIElementCopyAttributeValue(e, kAXChildrenAttribute as CFString, &v)
            return v as? [AXUIElement] ?? []
        }
        func attr(_ e: AXUIElement, _ k: String) -> CFTypeRef? { var v: CFTypeRef?; AXUIElementCopyAttributeValue(e, k as CFString, &v); return v }
        for list in kids(AXUIElementCreateApplication(pid)) {
            for item in kids(list) where (attr(item, kAXSubroleAttribute) as? String) == "AXTrashDockItem" {
                var p = CGPoint.zero, s = CGSize.zero
                guard let pv = attr(item, kAXPositionAttribute), let sv = attr(item, kAXSizeAttribute) else { continue }
                AXValueGetValue(pv as! AXValue, .cgPoint, &p); AXValueGetValue(sv as! AXValue, .cgSize, &s)
                return CGRect(x: p.x, y: primary.frame.maxY - p.y - s.height, width: s.width, height: s.height)
            }
        }
        return nil
    }

    /// The Dock is centred on the main display with the Trash at its far end. Close enough for an
    /// icon that shrinks and fades as it lands.
    static func estimate() -> CGRect? {
        guard let screen = NSScreen.screens.first else { return nil }
        // UserDefaults(suiteName:) gives stale or merged values for another app's domain; CFPreferences reads the Dock's own.
        func pref(_ k: String) -> Any? { CFPreferencesCopyAppValue(k as CFString, "com.apple.dock" as CFString) }
        let tile = CGFloat((pref("tilesize") as? NSNumber)?.doubleValue ?? 48)
        // A shown Dock shrinks the visible frame on its edge; a hidden one leaves only a few points.
        let fr = screen.frame, vf = screen.visibleFrame
        let inset = max(vf.minY - fr.minY, vf.minX - fr.minX, fr.maxX - vf.maxX)
        let hidden = inset < 12
        let pinned = pref("persistent-apps") as? [Any] ?? []
        let apps = pinned.count
        let others = (pref("persistent-others") as? [Any] ?? []).count
        let showRecents = (pref("show-recents") as? NSNumber)?.boolValue ?? true
        let recents = showRecents ? (pref("recent-apps") as? [Any] ?? []).count : 0
        // Running apps that aren't kept in the Dock get a tile too.
        let kept = Set(pinned.compactMap { Dock.path(of: $0 as? [String: Any] ?? [:]) })
        let extra = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.bundleIdentifier != "com.apple.finder" && !kept.contains($0.bundleURL?.path ?? "")
        }.count
        let loose = showRecents ? max(recents, extra) : extra
        let tiles = CGFloat(1 + apps + others + loose + 1)
        let seps = CGFloat(1 + (loose > 0 ? 1 : 0))
        let length = tiles * tile + seps * tile * 0.5 + 26
        let f = screen.frame, v = screen.visibleFrame
        switch pref("orientation") as? String ?? "bottom" {
        case "left":
            let x = hidden ? f.minX : f.minX + (v.minX - f.minX) / 2 - tile / 2
            return CGRect(x: x, y: f.midY - length / 2 + 13, width: tile, height: tile)
        case "right":
            let x = hidden ? f.maxX - tile : f.maxX - (f.maxX - v.maxX) / 2 - tile / 2
            return CGRect(x: x, y: f.midY - length / 2 + 13, width: tile, height: tile)
        default:
            let y = hidden ? f.minY - tile * 0.3 : f.minY + (v.minY - f.minY) / 2 - tile / 2
            return CGRect(x: f.midX + length / 2 - 13 - tile, y: y, width: tile, height: tile)
        }
    }
}

/// A see-through, click-through panel over the Dock's screen. Carriers that leave Crateloft's window fly here.
@MainActor
final class ScreenLayer {
    static let shared = ScreenLayer()
    private var panel: NSPanel?

    /// The main Crateloft window and the screen it's on.
    static var window: NSWindow? { NSApp.windows.first { $0.isVisible && $0.frame.width >= 900 && !($0 is NSPanel) } }

    /// A rect in the window's "root" space (top-left origin) in screen coordinates (bottom-left origin).
    static func toScreen(_ r: CGRect) -> CGRect? {
        guard let w = window, let cv = w.contentView else { return nil }
        let local = cv.isFlipped ? r : CGRect(x: r.minX, y: cv.bounds.height - r.maxY, width: r.width, height: r.height)
        return w.convertToScreen(cv.convert(local, to: nil))
    }

    /// The screen holding both the window and the Trash, or nil when they're on different displays.
    static func shared(_ trash: CGRect) -> NSScreen? {
        guard let w = window, let s = w.screen, s.frame.insetBy(dx: 0, dy: -80).intersects(trash) else { return nil }
        return s
    }

    func panelFrame(for screen: NSScreen) -> CGRect { screen.frame.insetBy(dx: 0, dy: -80) }

    /// Converts a screen rect into the panel's top-left space.
    func local(_ r: CGRect, _ screen: NSScreen) -> CGRect {
        let p = panelFrame(for: screen)
        return CGRect(x: r.minX - p.minX, y: p.maxY - r.maxY, width: r.width, height: r.height)
    }

    func show(on screen: NSScreen, flights: Flights) {
        let frame = panelFrame(for: screen)
        if panel == nil {
            let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false; p.ignoresMouseEvents = true
            p.level = .statusBar
            p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            p.contentView = NSHostingView(rootView: ScreenFlightView(flights: flights))
            panel = p
        }
        panel?.setFrame(frame, display: false)
        panel?.orderFrontRegardless()
    }

    func hideIfIdle(_ flights: Flights) { if flights.screenCarriers.isEmpty { panel?.orderOut(nil) } }
}

struct ScreenFlightView: View {
    var flights: Flights
    var body: some View {
        ZStack {
            ForEach(flights.screenCarriers) { c in
                TimelineView(.animation) { ctx in
                    let p = c.timeline.value(time: max(0, ctx.date.timeIntervalSince(c.start)))
                    AppIcon(path: c.icon, size: c.from.width)
                        .scaleEffect(p.scale)
                        .shadow(color: T.shadowInk.opacity(0.18 + 0.1 * p.lift), radius: 1 + 10 * p.lift, y: 1 + 9 * p.lift)
                        .opacity(p.opacity)
                        .position(x: c.from.midX + (c.to.midX - c.from.midX) * p.x, y: c.from.midY + (c.to.midY - c.from.midY) * p.y)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }
}
