import Foundation

struct LoginLaunchAgent {
    private static let label = "local.k10lighting.shuffler.start-at-login"
    private let bundleURL: URL
    private let plistURL: URL

    init(bundleURL: URL, libraryURL: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library", isDirectory: true)) {
        self.bundleURL = bundleURL.resolvingSymlinksInPath()
        plistURL = libraryURL.appendingPathComponent("LaunchAgents", isDirectory: true)
            .appendingPathComponent(Self.label + ".plist")
    }

    var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    func enable() throws {
        guard !bundleURL.pathComponents.contains("AppTranslocation") else {
            throw LaunchError.translocated
        }
        // launchd loads this one-shot agent at the next graphical login.
        let configuration: [String: Any] = [
            "Label": Self.label,
            "ProgramArguments": ["/usr/bin/open", "-g", bundleURL.path],
            "RunAtLoad": true,
            "LimitLoadToSessionType": "Aqua"
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: configuration, format: .xml, options: 0)
        try FileManager.default.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: plistURL, options: .atomic)
    }

    func disable() throws {
        guard isEnabled else { return }
        try FileManager.default.removeItem(at: plistURL)
    }

    private enum LaunchError: LocalizedError {
        case translocated

        var errorDescription: String? {
            "Move Keychron Scheduler to Applications, open it from there, and try again."
        }
    }
}
