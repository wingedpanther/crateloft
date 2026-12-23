import Foundation

/// Where an app sat in the Dock, so restore can put it back in the same place.
public struct DockSlot: Codable, Sendable, Hashable {
    public var index: Int
    /// The Dock's own tile dictionary, as a binary plist.
    public var tile: Data
}

/// Edits the Dock's list of kept apps. The Dock only rereads it on restart, so callers batch
/// their changes and restart once.
public enum Dock {
    static var key: CFString { "persistent-apps" as CFString }

    public static func path(of tile: [String: Any]) -> String? {
        guard let s = ((tile["tile-data"] as? [String: Any])?["file-data"] as? [String: Any])?["_CFURLString"] as? String else { return nil }
        let p = URL(string: s)?.path ?? s
        return p.count > 1 && p.hasSuffix("/") ? String(p.dropLast()) : p
    }

    /// Pure part of `remove`: takes the apps out of `list`, returning each one's slot by path.
    public static func removing(_ paths: Set<String>, from list: [[String: Any]]) -> (list: [[String: Any]], slots: [String: DockSlot]) {
        var kept: [[String: Any]] = [], slots: [String: DockSlot] = [:]
        for (i, tile) in list.enumerated() {
            if let p = path(of: tile), paths.contains(p), slots[p] == nil,
               let data = try? PropertyListSerialization.data(fromPropertyList: tile, format: .binary, options: 0) {
                slots[p] = DockSlot(index: i, tile: data)
            } else {
                kept.append(tile)
            }
        }
        return (kept, slots)
    }

    /// Pure part of `restore`: puts tiles back at their old positions, skipping apps already there.
    public static func inserting(_ slots: [DockSlot], into list: [[String: Any]]) -> [[String: Any]] {
        var out = list
        let present = Set(list.compactMap(path(of:)))
        for s in slots.sorted(by: { $0.index < $1.index }) {
            guard let tile = try? PropertyListSerialization.propertyList(from: s.tile, format: nil) as? [String: Any],
                  let p = path(of: tile), !present.contains(p) else { continue }
            out.insert(tile, at: min(max(s.index, 0), out.count))
        }
        return out
    }

    static func read(_ domain: String) -> [[String: Any]] {
        CFPreferencesCopyAppValue(key, domain as CFString) as? [[String: Any]] ?? []
    }

    static func write(_ list: [[String: Any]], _ domain: String) {
        CFPreferencesSetAppValue(key, list as CFArray, domain as CFString)
        CFPreferencesAppSynchronize(domain as CFString)
    }

    /// Takes the apps out of the Dock. Returns the slots it removed, keyed by app path.
    @discardableResult
    public static func remove(_ paths: [String], domain: String = "com.apple.dock", restart: Bool = true) -> [String: DockSlot] {
        let (list, slots) = removing(Set(paths), from: read(domain))
        guard !slots.isEmpty else { return [:] }
        write(list, domain)
        if restart { Sys.run("/usr/bin/killall", ["Dock"]) }
        return slots
    }

    public static func restore(_ slots: [DockSlot], domain: String = "com.apple.dock", restart: Bool = true) {
        guard !slots.isEmpty else { return }
        let before = read(domain)
        let after = inserting(slots, into: before)
        guard after.count != before.count else { return }
        write(after, domain)
        if restart { Sys.run("/usr/bin/killall", ["Dock"]) }
    }
}
