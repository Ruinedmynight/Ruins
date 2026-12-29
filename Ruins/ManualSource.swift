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

    @MainActor func fetch(using profile: CatProfile) async throws -> BoxFeed {
        guard profile.allowed else { throw Issue("需要先授权本机运行。") }
        let endpoint = profile.config
        let request = try await CatDevice.request(endpoint)
        let data = try await CatDevice.read(request)
        try Task.checkCancellation()
        var feed = try BoxFeed.parse(data, base: endpoint, name: name.isEmpty ? "猫爪 · 本机" : name)
        feed.url = url
        return feed
    }
}

extension BoxFeed {
    var profile: CatProfile? {
        guard let port = sites.first(where: { $0.plugin == "cat" && CatDevice.local($0.api) })?.api.port else { return nil }
        return CatDevice.profile(port)
    }
    var runsLocally: Bool { profile != nil }
}

extension BoxSite {
    var isPanel: Bool {
        plugin == "cat" && CatDevice.local(api) && api.deletingLastPathComponent().lastPathComponent == "baseset"
    }
}


extension BoxFeed {
    // Management belongs to the service, even when its video list omits baseset.
    var managementURL: URL? {
        if let profile {
            return profile.config.deletingLastPathComponent().appendingPathComponent("website")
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


extension BoxCatalog {
    static func loadSaved() -> [BoxFeed] {
        let prefs = UserDefaults.standard
        guard let data = prefs.data(forKey: "box.feeds"),
              let stored = try? JSONDecoder().decode([BoxFeed].self, from: data) else { return [] }
        do {
            let feeds = try isolate(stored)
            prefs.set(try JSONEncoder().encode(feeds), forKey: "box.feeds")
            return feeds
        } catch {
            // Never fall back to two providers sharing one set of credentials.
            return []
        }
    }

    static func isolate(_ stored: [BoxFeed]) throws -> [BoxFeed] {
        var used = Set<Int>()
        var siteIDs = Set<String>()
        return try stored.map { value in
            var feed = value
            if let profile = feed.profile, !used.insert(profile.port).inserted {
                // A legacy shared profile can be assigned only once. The other
                // subscriptions start with empty storage and require new consent.
                let isolated = try CatDevice.allocate()
                used.insert(isolated.port)
                for i in feed.sites.indices where feed.sites[i].api.port == profile.port && CatDevice.local(feed.sites[i].api) {
                    guard var components = URLComponents(url: feed.sites[i].api, resolvingAgainstBaseURL: false) else {
                        throw Issue("源地址无效。")
                    }
                    components.port = isolated.port
                    guard let api = components.url else { throw Issue("本机源迁移失败。") }
                    feed.sites[i].api = api
                }
            }
            if feed.sites.contains(where: { siteIDs.contains($0.id) }) {
                for index in feed.sites.indices { feed.sites[index].owner = feed.id }
            }
            siteIDs.formUnion(feed.sites.map(\.id))
            return feed
        }
    }

    func remove(_ feed: BoxFeed) {
        if let selected = UserDefaults.standard.string(forKey: "home.site"),
           feed.sites.contains(where: { $0.id == selected }) {
            UserDefaults.standard.removeObject(forKey: "home.site")
        }
        clearFailure(feed.id)
        feeds.removeAll { $0.id == feed.id }
        feed.profile?.revoke()
    }
}
