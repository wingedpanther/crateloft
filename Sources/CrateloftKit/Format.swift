import Foundation

public enum Fmt {
    public static func bytes(_ b: Int64) -> String {
        if b >= 1_000_000_000 { return String(format: "%.1f\u{00a0}GB", Double(b) / 1e9) }
        if b <= 0 { return "0\u{00a0}MB" }
        if b < 1_000_000 { return "\(max(1, Int((Double(b) / 1e3).rounded())))\u{00a0}KB" }
        return "\(max(1, Int((Double(b) / 1e6).rounded())))\u{00a0}MB"
    }
    public static func tag(_ n: Int) -> String { "No. " + String(format: "%04d", n) }
    public static func lastOpened(_ app: AppInfo, now: Date = Date()) -> String {
        guard let d = app.daysSinceUse(now: now) else { return "No record" }
        switch d {
        case ..<1: return "Today"
        case 1: return "Yesterday"
        case ..<14: return "\(d) days ago"
        case ..<60: return "\(d / 7) weeks ago"
        case ..<365: return "\(d / 30) months ago"
        default: return "Over a year ago"
        }
    }
}
