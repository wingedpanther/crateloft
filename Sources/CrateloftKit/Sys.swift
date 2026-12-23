import Foundation
import AppKit

public enum Sys {
    static let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

    @discardableResult
    static func run(_ tool: String, _ args: [String]) -> (Int32, String) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        do { try p.run() } catch { return (-1, "\(error)") }
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit(); return (p.terminationStatus, out)
    }

    public static func isRunning(_ bundleID: String) -> Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }

    public static func quit(_ bundleID: String, timeout: TimeInterval = 10) -> Bool {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        apps.forEach { $0.terminate() }
        let end = Date().addingTimeInterval(timeout)
        while Date() < end, apps.contains(where: { !$0.isTerminated }) { Thread.sleep(forTimeInterval: 0.2) }
        return apps.allSatisfy(\.isTerminated)
    }

    public static func forceQuit(_ bundleID: String) {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).forEach { $0.forceTerminate() }
        Thread.sleep(forTimeInterval: 0.5)
    }

    static var gui: String { "gui/\(getuid())" }

    public static func stopJobs(prefix: String) {
        for line in run("/bin/launchctl", ["list"]).1.split(separator: "\n") {
            guard let label = line.split(separator: "\t").last.map(String.init), label.hasPrefix(prefix) else { continue }
            run("/bin/launchctl", ["bootout", "\(gui)/\(label)"])
        }
    }

    public static func startAgent(_ plist: String) { run("/bin/launchctl", ["bootstrap", gui, plist]) }
    public static func unregister(_ app: String) { run(lsregister, ["-u", app]) }
    public static func register(_ app: String) { run(lsregister, ["-f", app]) }

    public static func importDefaults(_ plist: String) {
        run("/usr/bin/defaults", ["import", URL(fileURLWithPath: plist).deletingPathExtension().lastPathComponent, plist])
    }

    public static func remove(_ path: String) throws {
        var st = stat()
        guard lstat(path, &st) == 0 else { return }
        if st.st_mode & S_IFMT == S_IFDIR {
            run("/usr/bin/find", [path, "(", "-type", "d", "-o", "-type", "f", ")", "-exec", "/bin/chmod", "-N", "{}", "+"])
        }
        try FileManager.default.removeItem(atPath: path)
    }

    public static func move(_ from: String, to: String) throws {
        try FileManager.default.createDirectory(atPath: (to as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        guard rename(from, to) == 0 else { throw CrateloftError("Couldn't move \((from as NSString).lastPathComponent): \(String(cString: strerror(errno)))") }
    }

    public static func freeBytes(at path: String = NSHomeDirectory()) -> (free: Int64, total: Int64) {
        var url = URL(fileURLWithPath: path)
        while !FileManager.default.fileExists(atPath: url.path), url.path != "/" { url.deleteLastPathComponent() }
        let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey, .volumeTotalCapacityKey])
        let free = v?.volumeAvailableCapacityForImportantUsage.flatMap { $0 > 0 ? $0 : nil } ?? Int64(v?.volumeAvailableCapacity ?? 0)
        return (free, Int64(v?.volumeTotalCapacity ?? 0))
    }
}
