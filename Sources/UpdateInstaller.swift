import CryptoKit
import Darwin
import Foundation

enum UpdateInstaller {
    private enum InstallError: LocalizedError {
        case downloadFailed
        case checksumMismatch
        case invalidApp
        case incompatibleApp
        case extractionFailed
        case invalidSignature
        case installedAppChanged

        var errorDescription: String? {
            switch self {
            case .downloadFailed: return "GitHub couldn't provide the macOS ZIP."
            case .checksumMismatch: return "The downloaded ZIP didn't match the release checksum."
            case .invalidApp: return "The ZIP didn't contain the expected Keychron Scheduler version."
            case .incompatibleApp: return "The update doesn't support this Mac or its macOS version."
            case .extractionFailed: return "The downloaded ZIP couldn't be opened."
            case .invalidSignature: return "macOS couldn't verify the downloaded app's signature."
            case .installedAppChanged: return "The installed app changed while the update was being prepared. Open it again to check for updates."
            }
        }
    }

    static func downloadAndInstall(_ download: AppUpdate.Download, version: String, installedApp: Bundle,
                                   completion: @escaping (Result<Void, Error>) -> Void) {
        let destination = installedApp.bundleURL.resolvingSymlinksInPath()
        let installedVersion = installedApp.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let request = URLRequest(url: download.url, timeoutInterval: 60)
        let session = URLSession(configuration: .ephemeral)
        session.downloadTask(with: request) { archive, response, error in
            completion(Result {
                // Remove the ZIP before completion can terminate the app for relaunch.
                defer {
                    if let archive { try? FileManager.default.removeItem(at: archive) }
                }
                if let error { throw error }
                guard let archive, let response = response as? HTTPURLResponse, response.statusCode == 200,
                      let url = response.url, url.scheme == "https",
                      let host = url.host, ["github.com", "release-assets.githubusercontent.com",
                                           "objects.githubusercontent.com"].contains(host) else {
                    throw InstallError.downloadFailed
                }
                try install(archive: archive, sha256: download.sha256, version: version, at: destination,
                            installedVersion: installedVersion,
                            relaunch: scheduleRelaunch)
            })
        }.resume()
        session.finishTasksAndInvalidate()
    }

    static func install(archive: URL, sha256: String, version: String, at destination: URL,
                        installedVersion: String?,
                        relaunch: (URL) throws -> Void) throws {
        guard try checksum(of: archive) == sha256 else { throw InstallError.checksumMismatch }
        let files = FileManager.default
        let extraction = try temporaryDirectory(in: files.temporaryDirectory.resolvingSymlinksInPath())
        defer { try? files.removeItem(at: extraction) }
        try run("/usr/bin/ditto", ["-x", "-k", archive.path, extraction.path], failure: .extractionFailed)

        let app = extraction.appendingPathComponent("Keychron Scheduler.app", isDirectory: true)
        let properties = try app.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard properties.isDirectory == true, properties.isSymbolicLink == false, let bundle = Bundle(url: app),
              bundle.bundleIdentifier == "local.k10lighting.shuffler",
              bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version else {
            throw InstallError.invalidApp
        }
        guard let executable = bundle.executableURL, let architectures = bundle.executableArchitectures,
              architectures.contains(currentArchitecture),
              let minimum = bundle.object(forInfoDictionaryKey: "LSMinimumSystemVersion") as? String else {
            throw InstallError.incompatibleApp
        }
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let currentVersion = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        guard currentVersion.compare(minimum, options: .numeric) != .orderedAscending else {
            throw InstallError.incompatibleApp
        }
        let appPath = app.resolvingSymlinksInPath().path
        guard executable.resolvingSymlinksInPath().path.hasPrefix(appPath + "/") else {
            throw InstallError.invalidApp
        }

        // Stage beside the installed app so replacing two complete bundles is atomic.
        let staging = try temporaryDirectory(in: destination.deletingLastPathComponent())
        let replacement = staging.appendingPathComponent(app.lastPathComponent, isDirectory: true)
        var keepPrevious = false
        defer {
            if !keepPrevious { try? files.removeItem(at: staging) }
        }
        try files.copyItem(at: app, to: replacement)
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", replacement.path], failure: .invalidSignature)
        let installedInfo = destination.appendingPathComponent("Contents/Info.plist")
        let currentInfo = try? PropertyListSerialization.propertyList(
            from: Data(contentsOf: installedInfo), options: [], format: nil
        ) as? [String: Any]
        let destinationProperties = try destination.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard destinationProperties.isDirectory == true, destinationProperties.isSymbolicLink == false,
              currentInfo?["CFBundleIdentifier"] as? String == bundle.bundleIdentifier,
              let installedVersion, currentInfo?["CFBundleShortVersionString"] as? String == installedVersion else {
            throw InstallError.installedAppChanged
        }
        try swap(replacement, destination)
        do {
            try relaunch(destination)
        } catch {
            keepPrevious = true
            try swap(replacement, destination)
            keepPrevious = false
            throw error
        }
    }

    private static var currentArchitecture: NSNumber {
        #if arch(arm64)
        return NSNumber(value: NSBundleExecutableArchitectureARM64)
        #else
        return NSNumber(value: NSBundleExecutableArchitectureX86_64)
        #endif
    }

    private static func checksum(of archive: URL) throws -> String {
        let file = try FileHandle(forReadingFrom: archive)
        defer { try? file.close() }
        var hash = SHA256()
        while let data = try file.read(upToCount: 64 * 1024), !data.isEmpty {
            hash.update(data: data)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func temporaryDirectory(in parent: URL) throws -> URL {
        var path = parent.appendingPathComponent(".keychron-update.XXXXXXXX").path.utf8CString
        return try path.withUnsafeMutableBufferPointer { buffer in
            guard let result = mkdtemp(buffer.baseAddress!) else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: parent.path])
            }
            return URL(fileURLWithPath: String(cString: result), isDirectory: true)
        }
    }

    private static func swap(_ first: URL, _ second: URL) throws {
        guard renamex_np(first.path, second.path, UInt32(RENAME_SWAP)) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: second.path])
        }
    }

    private static func run(_ command: String, _ arguments: [String], failure: InstallError) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: command)
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw failure }
    }

    private static func scheduleRelaunch(at destination: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", """
            for attempt in $(/usr/bin/seq 1 100); do
                if ! kill -0 "$1" 2>/dev/null; then
                    exec /usr/bin/open -n -a "$2"
                fi
                /bin/sleep 0.1
            done
            """, "keychron-relaunch", String(ProcessInfo.processInfo.processIdentifier), destination.path]
        try process.run()
    }
}
