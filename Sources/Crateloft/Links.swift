import Foundation

enum Links {
    static let source = URL(string: "https://github.com/wingedpanther/crateloft")!
    static let coffee = URL(string: "https://buymeacoffee.com/wingedpanther")!
    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev" }
}
