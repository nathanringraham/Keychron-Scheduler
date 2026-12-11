import Foundation

@main
enum AppUpdateTests {
    static func main() throws {
        let checksum = String(repeating: "ab", count: 32)
        let latest = release("v1.10.0", asset: "Keychron-Scheduler-1.10.0-macOS.zip",
                             body: "Improved update dialog.", digest: "sha256:\(checksum)")
        let update = try AppUpdate.availableUpdate(from: latest, installedVersion: "1.9.9")
        precondition(update?.version == "1.10.0", "Compare version components numerically")
        precondition(
            update?.releaseURL.absoluteString == "https://github.com/nathanringraham/Keychron-Scheduler/releases/tag/v1.10.0",
            "Open the exact release"
        )
        precondition(update?.releaseNotes == "Improved update dialog.")
        precondition(update?.download?.sha256 == checksum)
        precondition(update?.download?.url.lastPathComponent == "Keychron-Scheduler-1.10.0-macOS.zip")
        for digest in [nil, "sha256:abcd", "sha256:" + String(repeating: "x", count: 64)] {
            let releaseWithoutChecksum = release("v1.10.0", asset: "Keychron-Scheduler-1.10.0-macOS.zip", digest: digest)
            let manualUpdate = try AppUpdate.availableUpdate(from: releaseWithoutChecksum, installedVersion: "1.9.9")
            precondition(manualUpdate?.version == "1.10.0" && manualUpdate?.download == nil)
        }
        try expectIgnored(latest, installedVersion: "1.10.0")
        try expectIgnored(latest, installedVersion: "2.0.0")
        try expectIgnored(release("v2.0.0", draft: true), installedVersion: "1.0.1")
        try expectIgnored(release("v2.0.0-beta.1", prerelease: true), installedVersion: "1.0.1")
        expectRejected(release("v2.0.0", asset: "Keychron-Scheduler-2.0.0-Windows.zip"))
        expectRejected(release("v2.0.0", asset: "Keychron-Scheduler-2.0.0-macOS.zip", state: "new"))
        expectRejected(release("v2.0.0-beta.1"))
        print("App update tests passed")
    }

    private static func expectIgnored(_ data: Data, installedVersion: String) throws {
        let update = try AppUpdate.availableUpdate(from: data, installedVersion: installedVersion)
        precondition(update == nil, "This release should not be offered")
    }

    private static func expectRejected(_ data: Data) {
        do {
            _ = try AppUpdate.availableUpdate(from: data, installedVersion: "1.0.1")
            preconditionFailure("Expected the release check to report an error")
        } catch {
            // The menu reports this error when the user checks manually.
        }
    }

    private static func release(_ tag: String, draft: Bool = false, prerelease: Bool = false,
                                asset: String = "unused.zip", state: String = "uploaded",
                                body: String = "", digest: String? = nil) -> Data {
        let checksum = digest.map { "\"\($0)\"" } ?? "null"
        return Data("""
            {"tag_name":"\(tag)","draft":\(draft),"prerelease":\(prerelease),
             "body":"\(body)","assets":[{"name":"\(asset)","state":"\(state)","digest":\(checksum)}]}
            """.utf8)
    }
}
