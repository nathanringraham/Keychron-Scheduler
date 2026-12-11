import Foundation

struct AppUpdate {
    let version: String
    let releaseURL: URL
    let releaseNotes: String
    let download: Download?

    struct Download {
        let url: URL
        let sha256: String
    }

    private static let repository = "nathanringraham/Keychron-Scheduler"
    private static let endpoint = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    private static let releasesURL = URL(string: "https://github.com/\(repository)/releases")!

    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let state: String
            let digest: String?
        }

        let tagName: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
        let body: String?
    }

    private enum CheckError: LocalizedError {
        case badResponse
        case unsupportedVersion
        case missingDownload(String)

        var errorDescription: String? {
            switch self {
            case .badResponse:
                return "GitHub couldn't provide the latest release. Try again later."
            case .unsupportedVersion:
                return "The app couldn't compare the installed version with the GitHub release."
            case .missingDownload(let version):
                return "Version \(version) is published, but its macOS ZIP isn't available yet."
            }
        }
    }

    static func check(installedVersion: String, completion: @escaping (Result<AppUpdate?, Error>) -> Void) {
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: request) { data, response, error in
            completion(Result {
                if let error { throw error }
                guard let response = response as? HTTPURLResponse, response.statusCode == 200, let data else {
                    throw CheckError.badResponse
                }
                return try availableUpdate(from: data, installedVersion: installedVersion)
            })
        }.resume()
    }

    static func availableUpdate(from data: Data, installedVersion: String) throws -> AppUpdate? {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let release = try decoder.decode(Release.self, from: data)
        guard !release.draft, !release.prerelease else { return nil }
        let version = release.tagName.hasPrefix("v") ? String(release.tagName.dropFirst()) : release.tagName
        guard let latest = versionComponents(version), let installed = versionComponents(installedVersion) else {
            throw CheckError.unsupportedVersion
        }
        guard installed.lexicographicallyPrecedes(latest) else { return nil }
        let assetName = "Keychron-Scheduler-\(version)-macOS.zip"
        guard let asset = release.assets.first(where: { $0.name == assetName && $0.state == "uploaded" }) else {
            throw CheckError.missingDownload(version)
        }
        let releaseURL = releasesURL.appendingPathComponent("tag").appendingPathComponent(release.tagName)
        let downloadURL = releasesURL.appendingPathComponent("download")
            .appendingPathComponent(release.tagName).appendingPathComponent(assetName)
        let download = verifiedDigest(asset.digest).map { Download(url: downloadURL, sha256: $0) }
        let notes = release.body?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return AppUpdate(version: version, releaseURL: releaseURL, releaseNotes: notes, download: download)
    }

    private static func verifiedDigest(_ digest: String?) -> String? {
        guard let digest, digest.hasPrefix("sha256:") else { return nil }
        let hex = digest.dropFirst("sha256:".count).lowercased()
        guard hex.utf8.count == 64, hex.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            return nil
        }
        return hex
    }

    private static func versionComponents(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        let numbers = parts.compactMap { part -> Int? in
            guard part.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
            return Int(part)
        }
        return numbers.count == parts.count ? numbers : nil
    }
}
