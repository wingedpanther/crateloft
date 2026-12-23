// Crateloft's privileged helper. launchd starts it as root when Crateloft connects, after the user has
// approved it once in System Settings › General › Login Items. It only accepts Crateloft, signed by
// the same team, and only does the checked file steps in CrateloftKit's HelperPolicy.
import Foundation
import CrateloftKit

final class Service: NSObject, CrateloftHelperProtocol {
    let uid: uid_t
    init(uid: uid_t) { self.uid = uid }

    func run(_ ops: Data, reply: @escaping (String?) -> Void) {
        guard let steps = try? JSONDecoder().decode([AdminOp].self, from: ops) else { return reply("Couldn't read the steps") }
        guard let pw = getpwuid(uid), let dir = pw.pointee.pw_dir else { return reply("Unknown user") }
        let home = String(cString: dir)
        // Agents load into the asking user's GUI session, never someone else's.
        let mine = steps.map { op -> AdminOp in
            switch op {
            case .stopJob(let p, _): return .stopJob(plist: p, uid: uid)
            case .startJob(let p, _): return .startJob(plist: p, uid: uid)
            default: return op
            }
        }
        if let refusal = HelperPolicy.check(mine, home: home) { return reply(refusal) }
        reply(HelperOps.perform(mine))
    }

    func version(reply: @escaping (Int) -> Void) { reply(Helper.version) }
}

final class Listener: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
        c.exportedInterface = NSXPCInterface(with: CrateloftHelperProtocol.self)
        c.exportedObject = Service(uid: c.effectiveUserIdentifier)
        c.resume()
        return true
    }
}

// An unsigned or ad hoc helper has no team to check callers against, so it refuses to start.
guard let requirement = Helper.clientRequirement else { exit(1) }
let listener = NSXPCListener(machServiceName: Helper.label)
// macOS checks the caller's signature before the delegate sees the connection.
listener.setConnectionCodeSigningRequirement(requirement)
let delegate = Listener()
listener.delegate = delegate
listener.resume()
dispatchMain()
