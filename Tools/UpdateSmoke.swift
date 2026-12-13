import Foundation

final class UpdateStub: URLProtocol {
    static var responses: [String: (Int, Data)] = [:]
    static var headers: [String: [String: String]] = [:]
    static var requests: [String] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        Self.requests.append(url.absoluteString)
        let (status, data) = Self.responses[url.absoluteString] ?? (404, Data())
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                       headerFields: Self.headers[url.absoluteString])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main
struct UpdateSmoke {
    static func main() async throws {
        let repo = "https://github.com/LuoJuly/Carwithin_NIU"
        let base = repo + "/releases/download/ios-v1.0.1/"
        let api = "https://api.github.com/repos/LuoJuly/Carwithin_NIU/releases?per_page=30&page=1"
        let api2 = "https://api.github.com/repos/LuoJuly/Carwithin_NIU/releases?per_page=30&page=2"
        let checksum = String(repeating: "a", count: 64)
        let ipa: [String: Any] = ["id": 2, "name": "CarWithin.ipa", "size": 100,
                                  "browser_download_url": base + "CarWithin.ipa"]
        let manifestAsset: [String: Any] = ["id": 3, "name": "ios-update.json", "size": 800,
                                            "browser_download_url": base + "ios-update.json"]
        var manifest: [String: Any] = ["schemaVersion": 1, "product": "CarWithin", "platform": "ios",
            "version": "1.0.1", "build": 13, "minimumOSVersion": "16.4", "releaseTag": "ios-v1.0.1",
            "ipaName": "CarWithin.ipa", "size": 100, "sha256": checksum, "notes": "Short summary"]
        var release: [String: Any] = ["id": 1, "tag_name": "ios-v1.0.1", "name": "CarWithin iOS 1.0.1",
            "body": "Full release notes", "published_at": "2026-01-02T03:04:05Z",
            "draft": false, "prerelease": false, "assets": [ipa, manifestAsset]]
        let androidRelease: [String: Any] = ["id": 9, "tag_name": "android-v1.1.4-niu.3",
            "name": "CarWithin Android 1.1.4", "body": "Android notes", "published_at": "2026-01-03T03:04:05Z",
            "draft": false, "prerelease": false, "assets": []]
        let prerelease: [String: Any] = ["id": 10, "tag_name": "ios-v9.0.0-niu.1", "name": "Preview",
            "body": "", "published_at": "2026-01-04T03:04:05Z", "draft": false, "prerelease": true, "assets": []]
        let niuRelease: [String: Any] = ["id": 11, "tag_name": "ios-v1.5.32-niu.3",
            "name": "CarWithin iOS 1.5.32 NIU 3", "body": "NIU notes",
            "published_at": "2026-01-01T03:04:05Z", "draft": false, "prerelease": false, "assets": [
                ["id": 12, "name": "CarWithin-NIU-51f64b0-unsigned.ipa", "size": 100,
                 "browser_download_url": repo + "/releases/download/ios-v1.5.32-niu.3/CarWithin-NIU-51f64b0-unsigned.ipa"]]]
        func publish(_ releases: [[String: Any]]? = nil) throws {
            UpdateStub.responses[api] = (200, try JSONSerialization.data(withJSONObject: releases ?? [androidRelease, prerelease, release]))
            UpdateStub.responses[api2] = (200, try JSONSerialization.data(withJSONObject: []))
            UpdateStub.headers.removeValue(forKey: api)
            UpdateStub.responses[base + "ios-update.json"] = (200, try JSONSerialization.data(withJSONObject: manifest))
        }
        try publish()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [UpdateStub.self]
        let service = AppReleaseService(session: URLSession(configuration: configuration))
        let latest = try await service.latest()
        assert(latest.tag_name == "ios-v1.0.1", "Android and prerelease entries must be skipped")
        assert(latest.displayVersion == "1.0.1")
        assert(latest.update?.notes == "Short summary" && latest.body == "Full release notes")
        assert(latest.downloadableIPA?.sha256 == checksum)
        assert(latest.update?.localizedNotes(english: true) == "Short summary")
        let history = try await service.history(page: 1)
        assert(history.releases.map(\.tag_name) == ["ios-v1.0.1"], "History stays on iOS releases")
        manifest["notesEn"] = "English summary"
        try publish()
        let bilingual = try await service.latest()
        assert(bilingual.update?.localizedNotes(english: true) == "English summary")
        assert(bilingual.update?.localizedNotes(english: false) == "Short summary")
        manifest["notesEn"] = "  \n "
        try publish()
        let blankEnglish = try await service.latest()
        assert(blankEnglish.update?.localizedNotes(english: true) == "Short summary")
        manifest.removeValue(forKey: "notesEn")
        try publish()
        UpdateStub.requests.removeAll()
        _ = try await service.latest()
        let suite = "CarWithin.UpdateSmoke." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let policy = AppUpdatePolicy(defaults: defaults)
        assert(policy.shouldOffer(latest, installedBuild: 12))
        assert(!policy.shouldOffer(latest, installedBuild: 13))
        assert(!policy.shouldOffer(latest, installedBuild: 14))
        var lowerVersion = latest
        lowerVersion.update = IOSUpdateMetadata(schemaVersion: 1, product: "CarWithin", platform: "ios", version: "0.1.0",
            build: 14, minimumOSVersion: "16.4", releaseTag: "ios-v0.1.0", ipaName: "CarWithin.ipa", size: 100, sha256: checksum, notes: "Test")
        assert(policy.shouldOffer(lowerVersion, installedBuild: 13), "Only build controls ordering")
        policy.ignore(latest)
        assert(!policy.shouldOffer(latest, installedBuild: 12))
        assert(policy.shouldOffer(lowerVersion, installedBuild: 12), "Ignoring build 13 must not hide build 14")
        policy.succeeded(now: 100_000)
        assert(!policy.shouldCheck(now: 100_001))
        assert(policy.shouldCheck(now: 100_000 + 86400))
        _ = try await service.latest()
        assert(UpdateStub.requests.filter { $0 == base + "ios-update.json" }.count == 2)
        _ = try await service.latestTag()
        assert(UpdateStub.requests.filter { $0 == base + "ios-update.json" }.count == 2, "Browsing history must not count as checking")

        // A release without ios-update.json is usable for manual details but never offers an in-app download.
        release["assets"] = [ipa]
        try publish()
        UpdateStub.responses.removeValue(forKey: base + "ios-update.json")
        let unmanifested = try await service.latest()
        assert(unmanifested.tag_name == "ios-v1.0.1" && unmanifested.update == nil)
        assert(unmanifested.downloadableIPA == nil, "No manifest means no verified in-app download")
        assert(unmanifested.pageURL.absoluteString == repo + "/releases/tag/ios-v1.0.1")
        assert(!policy.shouldOffer(unmanifested, installedBuild: 0))

        // A short first page with only newer Android plus a Link next must still reach the NIU iOS release.
        let savedResponses = UpdateStub.responses
        let savedHeaders = UpdateStub.headers
        try publish([androidRelease])
        UpdateStub.headers[api] = ["Link": "<\(api2)>; rel=\"next\""]
        UpdateStub.responses[api2] = (200, try JSONSerialization.data(withJSONObject: [niuRelease]))
        let paged = try await service.latestTag()
        assert(paged == "ios-v1.5.32-niu.3", "Page without the current platform must be skipped")
        let pagedLatest = try await service.latest()
        assert(pagedLatest.displayVersion == "1.5.32-niu.3")
        assert(pagedLatest.pageURL.absoluteString == repo + "/releases/tag/ios-v1.5.32-niu.3")
        assert(pagedLatest.update == nil && pagedLatest.downloadableIPA == nil)
        UpdateStub.responses = savedResponses
        UpdateStub.headers = savedHeaders

        // Lists with no iOS release report the release itself as missing.
        try publish([androidRelease])
        UpdateStub.responses[api2] = (200, try JSONSerialization.data(withJSONObject: []))
        do { _ = try await service.latest(); fatalError("Missing iOS release accepted") }
        catch ReleaseError.missing {}

        release["assets"] = [ipa, manifestAsset]
        try publish()
        manifest["product"] = "OtherApp"
        try publish()
        do { _ = try await service.latest(); fatalError("Foreign product accepted") }
        catch ReleaseError.invalid {}
        manifest["product"] = "CarWithin"
        manifest["size"] = 101
        try publish()
        do { _ = try await service.latest(); fatalError("Mismatched IPA size accepted") }
        catch ReleaseError.invalid {}
        manifest["size"] = 100
        manifest["releaseTag"] = "ios-v1.0.2"
        try publish()
        do { _ = try await service.latest(); fatalError("Mismatched release tag accepted") }
        catch ReleaseError.invalid {}
        print("Fork tag selection, mixed history, no-manifest fallback and strict validation checks passed")
    }
}
