import Foundation
import Security
import ServiceManagement

/// One root-only step. The engine builds these; a runner carries them out as root.
public enum AdminOp: Codable, Sendable, Equatable {
    /// Unload a launchd job before its plist moves. `uid` picks the GUI domain for agents.
    case stopJob(plist: String, uid: UInt32)
    case startJob(plist: String, uid: UInt32)
    /// Rename, creating the parent folder first.
    case move(from: String, to: String)
    /// Clear ACLs, then delete.
    case remove(path: String)
    /// `chown -R uid:gid`.
    case own(path: String, owner: String)

    /// The same step as /bin/sh lines, for the password-prompt route.
    public var shellLines: [String] {
        switch self {
        case .stopJob(let p, let uid): return Self.job("bootout", p, uid).map { [$0] } ?? []
        case .startJob(let p, let uid): return Self.job("bootstrap", p, uid).map { [$0] } ?? []
        case .move(let from, let to):
            return ["/bin/mkdir -p \(Shell.q((to as NSString).deletingLastPathComponent))", "/bin/mv \(Shell.q(from)) \(Shell.q(to))"]
        case .remove(let p): return ["/bin/chmod -RN \(Shell.q(p)) 2>/dev/null || true", "/bin/rm -rf \(Shell.q(p))"]
        case .own(let p, let o): return ["/usr/sbin/chown -R \(o) \(Shell.q(p))"]
        }
    }

    static func job(_ verb: String, _ plist: String, _ uid: UInt32) -> String? {
        guard let domain = AdminOp.domain(plist, uid) else { return nil }
        return "/bin/launchctl \(verb) \(domain) \(Shell.q(plist)) 2>/dev/null || true"
    }

    /// launchd domain for a plist Crateloft may load or unload. Nil for anything else.
    public static func domain(_ plist: String, _ uid: UInt32) -> String? {
        if plist.hasPrefix("/Library/LaunchDaemons/") { return "system" }
        if plist.hasPrefix("/Library/LaunchAgents/") { return "gui/\(uid)" }
        return nil
    }
}

/// Runs root steps. Either through the helper (no prompt) or through a macOS password prompt.
public protocol AdminRunner: Sendable {
    func run(_ ops: [AdminOp], reason: String) throws
}

public enum AdminError: Error, Sendable, Equatable {
    case cancelled
    case failed(String)
}

public enum Shell {
    /// Single-quotes a value for /bin/sh.
    public static func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}

/// The password route. One prompt covers several calls: macOS keeps the authorization for
/// about five minutes inside the process that asked.
public struct MacAdmin: AdminRunner {
    public init() {}

    public func run(_ ops: [AdminOp], reason: String) throws {
        let lines = ops.flatMap(\.shellLines)
        guard !lines.isEmpty else { return }
        let esc = { (s: String) in s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }
        let script = (["set -e"] + lines).joined(separator: "\n")
        let source = "do shell script \"\(esc(script))\" with prompt \"\(esc(reason))\" with administrator privileges"
        // NSAppleScript keeps its authorization per process, so it runs in Crateloft rather than in osascript.
        let work = { () -> (ok: Bool, code: Int, message: String) in
            var err: NSDictionary?
            let ok = NSAppleScript(source: source)?.executeAndReturnError(&err) != nil
            return (ok, (err?[NSAppleScript.errorNumber] as? Int) ?? 0, (err?[NSAppleScript.errorMessage] as? String) ?? "")
        }
        let r = Thread.isMainThread ? work() : DispatchQueue.main.sync(execute: work)
        if r.ok { return }
        if r.code == -128 { throw AdminError.cancelled }
        throw AdminError.failed(r.message)
    }
}

/// Builds the root-only steps. Kept apart from the engine so tests can read them.
enum AdminSteps {
    static func stopJob(_ plist: String) -> AdminOp? {
        AdminOp.domain(plist, getuid()) == nil ? nil : .stopJob(plist: plist, uid: getuid())
    }
    static func startJob(_ plist: String) -> AdminOp? {
        AdminOp.domain(plist, getuid()) == nil ? nil : .startJob(plist: plist, uid: getuid())
    }
    static func move(_ from: String, to: String) -> AdminOp { .move(from: from, to: to) }
    static func remove(_ path: String) -> AdminOp { .remove(path: path) }
    static func own(_ path: String, _ owner: String) -> AdminOp { .own(path: path, owner: owner) }
}

// MARK: - The helper

/// Names shared by the app and the helper.
public enum Helper {
    public static let label = "io.github.wingedpanther.crateloft.helper"
    public static let plistName = label + ".plist"
    public static let appID = "io.github.wingedpanther.crateloft"
    /// The team that signed this copy. The app and the helper only trust each other
    /// when both carry the same team, so anyone can sign their own build.
    public static let team: String? = {
        var me: SecCode?
        var stat: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCopyStaticCode(me, [], &stat) == errSecSuccess, let stat,
              SecCodeCopySigningInformation(stat, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess
        else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }()
    static func requirement(_ id: String) -> String? {
        team.map { "anchor apple generic and identifier \"\(id)\" and certificate leaf[subject.OU] = \"\($0)\"" }
    }
    public static var clientRequirement: String? { requirement(appID) }
    static var helperRequirement: String? { requirement(label) }
    public static let version = 1
}

/// The XPC interface. Steps travel as JSON so the interface stays one method.
@objc public protocol CrateloftHelperProtocol {
    func run(_ ops: Data, reply: @escaping (String?) -> Void)
    func version(reply: @escaping (Int) -> Void)
}

public enum HelperStatus: Sendable, Equatable {
    case off, waitingForApproval, on, missing
}

/// Registers the helper with launchd through SMAppService. macOS asks the user to approve it
/// once in System Settings › General › Login Items.
public enum HelperService {
    static var service: SMAppService { .daemon(plistName: Helper.plistName) }

    static var bundled: Bool {
        FileManager.default.fileExists(atPath: Bundle.main.bundlePath + "/Contents/Library/LaunchDaemons/" + Helper.plistName)
    }

    public static var status: HelperStatus {
        // Ad hoc builds have no team, so the helper and the app can't check each other.
        guard Helper.team != nil else { return .missing }
        switch service.status {
        case .enabled: return .on
        case .requiresApproval: return .waitingForApproval
        // macOS also says notFound for a helper that was never registered, so look in the bundle.
        case .notFound: return bundled ? .off : .missing
        default: return .off
        }
    }

    /// Registers, then opens Login Items if macOS wants approval.
    @discardableResult
    public static func turnOn() -> HelperStatus {
        do { try service.register() } catch { /* already registered or waiting: status says which */ }
        if status == .waitingForApproval { SMAppService.openSystemSettingsLoginItems() }
        return status
    }

    public static func turnOff() {
        try? service.unregister()
    }

    public static func openLoginItems() { SMAppService.openSystemSettingsLoginItems() }
}

/// Sends steps to the helper. If the helper can't be reached before any step runs, falls back
/// to the password prompt, so a broken helper never blocks a batch.
public struct HelperAdmin: AdminRunner {
    let fallback: AdminRunner
    public init(fallback: AdminRunner = MacAdmin()) { self.fallback = fallback }

    enum Outcome { case done, refused(String), unreachable }

    public func run(_ ops: [AdminOp], reason: String) throws {
        guard !ops.isEmpty else { return }
        guard HelperService.status == .on else { return try fallback.run(ops, reason: reason) }
        switch send(ops) {
        case .done: return
        case .refused(let m): throw AdminError.failed(m)
        case .unreachable: try fallback.run(ops, reason: reason)
        }
    }

    func send(_ ops: [AdminOp]) -> Outcome {
        guard let data = try? JSONEncoder().encode(ops), let req = Helper.helperRequirement else { return .unreachable }
        let c = NSXPCConnection(machServiceName: Helper.label, options: .privileged)
        c.remoteObjectInterface = NSXPCInterface(with: CrateloftHelperProtocol.self)
        c.setCodeSigningRequirement(req)
        c.resume()
        defer { c.invalidate() }
        let box = OutcomeBox()
        let proxy = c.synchronousRemoteObjectProxyWithErrorHandler { _ in box.set(.unreachable) } as? CrateloftHelperProtocol
        proxy?.run(data) { err in box.set(err.map { .refused($0) } ?? .done) }
        return box.value ?? .unreachable
    }
}

final class OutcomeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var v: HelperAdmin.Outcome?
    func set(_ o: HelperAdmin.Outcome) { lock.lock(); if v == nil { v = o }; lock.unlock() }
    var value: HelperAdmin.Outcome? { lock.lock(); defer { lock.unlock() }; return v }
}

// MARK: - What the helper will do

/// Checks steps before the helper runs any of them. The helper runs as root, so it only
/// touches the places an app's files live, and only inside the asking user's own home.
public enum HelperPolicy {
    static let systemRoots = ["/Applications/", "/Library/LaunchAgents/", "/Library/LaunchDaemons/", "/Library/PrivilegedHelperTools/",
                              "/Library/Application Support/", "/Library/Preferences/", "/Library/Caches/", "/Library/Logs/", "/Volumes/"]

    public static func check(_ ops: [AdminOp], home: String) -> String? {
        for op in ops {
            switch op {
            case .stopJob(let p, _), .startJob(let p, _):
                guard AdminOp.domain(p, 0) != nil, clean(p), p.hasSuffix(".plist") else { return "Refused job \(p)" }
            case .move(let a, let b):
                guard allowed(a, home), allowed(b, home) else { return "Refused move \(a) → \(b)" }
            case .remove(let p):
                guard allowed(p, home) else { return "Refused remove \(p)" }
            case .own(let p, let o):
                guard allowed(p, home), o.range(of: #"^\d+:\d+$"#, options: .regularExpression) != nil else { return "Refused owner \(o) for \(p)" }
            }
        }
        return nil
    }

    static func clean(_ p: String) -> Bool {
        p.hasPrefix("/") && !p.split(separator: "/").contains { $0 == ".." || $0 == "." } && !p.contains("//")
    }

    /// Something inside one of the allowed folders, never the folder itself.
    static func allowed(_ p: String, _ home: String) -> Bool {
        guard clean(p), !home.isEmpty, home != "/" else { return false }
        let roots = systemRoots + [home + "/"]
        return roots.contains { p.hasPrefix($0) && p.count > $0.count }
    }
}

/// Carries out checked steps. Used by the helper as root, and by tests as the current user.
public enum HelperOps {
    /// Returns nil on success, else which step failed. Stops at the first failure, like `set -e`.
    public static func perform(_ ops: [AdminOp], skipJobsAndOwners: Bool = false) -> String? {
        let fm = FileManager.default
        for (i, op) in ops.enumerated() {
            switch op {
            case .stopJob(let p, let uid), .startJob(let p, let uid):
                guard !skipJobsAndOwners, let d = AdminOp.domain(p, uid) else { continue }
                let verb = { if case .stopJob = op { return "bootout" } else { return "bootstrap" } }()
                _ = Sys.run("/bin/launchctl", [verb, d, p])
            case .move(let from, let to):
                do {
                    try fm.createDirectory(atPath: (to as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                    try fm.moveItem(atPath: from, toPath: to)
                } catch { return "Step \(i + 1): couldn't move \(from): \(error.localizedDescription)" }
            case .remove(let p):
                _ = Sys.run("/bin/chmod", ["-RN", p])
                guard fm.fileExists(atPath: p) || (try? fm.destinationOfSymbolicLink(atPath: p)) != nil else { continue }
                do { try fm.removeItem(atPath: p) } catch { return "Step \(i + 1): couldn't remove \(p): \(error.localizedDescription)" }
            case .own(let p, let o):
                guard !skipJobsAndOwners else { continue }
                let (code, out) = Sys.run("/usr/sbin/chown", ["-R", o, p])
                if code != 0 { return "Step \(i + 1): couldn't set owner of \(p): \(out)" }
            }
        }
        return nil
    }
}
