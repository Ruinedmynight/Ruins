import Foundation

enum SubscriptionMigration {
    // Only the retired embedded service used HTTP loopback spider routes.
    static func load(_ defaults: UserDefaults = .standard) -> [BoxFeed] {
        guard let data = defaults.data(forKey: "box.feeds"),
              let stored = try? JSONDecoder().decode([BoxFeed].self, from: data) else { return [] }
        var removed = Set<String>()
        let feeds = stored.compactMap { original -> BoxFeed? in
            var feed = original
            feed.sites.removeAll { site in
                guard site.plugin == "cat", site.api.scheme == "http",
                      site.api.host == "127.0.0.1", site.api.path.hasPrefix("/spider/") else { return false }
                removed.insert(site.id)
                return true
            }
            return !original.sites.isEmpty && feed.sites.isEmpty ? nil : feed
        }
        if !removed.isEmpty, let updated = try? JSONEncoder().encode(feeds) {
            defaults.set(updated, forKey: "box.feeds")
            if let home = defaults.string(forKey: "home.site"), removed.contains(home) {
                defaults.removeObject(forKey: "home.site")
            }
        }
        return feeds
    }
}
