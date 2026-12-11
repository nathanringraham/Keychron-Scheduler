import Foundation

@main
enum LoginLaunchAgentTests {
    static func main() throws {
        let files = FileManager.default
        let library = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? files.removeItem(at: library) }
        let bundleURL = URL(fileURLWithPath: "/Applications/Keychron Scheduler.app", isDirectory: true)
        let agent = LoginLaunchAgent(bundleURL: bundleURL, libraryURL: library)
        precondition(!agent.isEnabled)

        try agent.enable()
        precondition(agent.isEnabled)
        let folder = library.appendingPathComponent("LaunchAgents", isDirectory: true)
        let entries = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        precondition(entries.count == 1)
        let data = try Data(contentsOf: entries[0])
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        precondition(plist?["Label"] as? String == entries[0].deletingPathExtension().lastPathComponent)
        precondition(plist?["ProgramArguments"] as? [String] == ["/usr/bin/open", "-g", bundleURL.path])
        precondition(plist?["RunAtLoad"] as? Bool == true)
        precondition(plist?["LimitLoadToSessionType"] as? String == "Aqua")
        precondition(plist?["KeepAlive"] == nil)

        try agent.disable()
        try agent.disable()
        precondition(!agent.isEnabled)

        let transientBundle = URL(fileURLWithPath: "/private/var/folders/test/AppTranslocation/Keychron Scheduler.app")
        let transientAgent = LoginLaunchAgent(bundleURL: transientBundle, libraryURL: library)
        do {
            try transientAgent.enable()
            preconditionFailure("A translocated app URL must not be written to a login agent")
        } catch {
            precondition(!transientAgent.isEnabled)
        }

        print("Login launch agent tests passed")
    }
}
