import Foundation

// Produced only after a user-supplied bootstrap has been fetched and checked.
// The downloaded bootstrap is inspected as data and never executed.
struct ManualSource: Error, Identifiable {
    let url: URL
    let name: String
    var id: URL { url }

    static func recognizes(_ data: Data) -> Bool {
        if CatDevice.hash(data) == CatDevice.shellHash { return true }
        let text = String(decoding: data.prefix(1_500_000), as: UTF8.self)
        return text.contains("catpaw") && text.contains("module.exports")
    }

    @MainActor func fetch() async throws -> BoxFeed {
        guard CatDevice.allowed else { throw Issue("需要先授权本机运行。") }
        let endpoint = CatDevice.config
        let request = try await CatDevice.request(endpoint)
        let data = try await CatDevice.read(request)
        try Task.checkCancellation()
        var feed = try BoxFeed.parse(data, base: endpoint, name: name.isEmpty ? "猫爪 · 本机" : name)
        feed.url = url
        return feed
    }
}

extension BoxFeed {
    var runsLocally: Bool { sites.contains { $0.plugin == "cat" && CatDevice.local($0.api) } }
}

extension BoxSite {
    var isPanel: Bool {
        plugin == "cat" && CatDevice.local(api) && api.deletingLastPathComponent().lastPathComponent == "baseset"
    }
}


extension BoxFeed {
    // Management belongs to the service, even when its video list omits baseset.
    var managementURL: URL? {
        if runsLocally {
            return CatDevice.config.deletingLastPathComponent().appendingPathComponent("website")
        }
        guard url.lastPathComponent == "config", Catalog.web(url.absoluteString) != nil,
              sites.contains(where: { $0.plugin == "cat" && $0.api.scheme == url.scheme &&
                  $0.api.host == url.host && $0.api.port == url.port }),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        parts.query = nil
        parts.fragment = nil
        return parts.url?.deletingLastPathComponent().appendingPathComponent("website")
    }
}
