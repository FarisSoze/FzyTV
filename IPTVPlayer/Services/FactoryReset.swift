import Foundation

extension Notification.Name {
    /// Every player stops (factory reset).
    static let fzyStopAllPlayback = Notification.Name("fzy.stopAllPlayback")
}

/// "Erase all data" in Settings: the app starts again as if just installed, without a restart.
/// Same scope as Windows (desktop/lib/services/factory_reset.dart).
@MainActor
enum FactoryReset {
    static func run() {
        // 1. Stop work that could write data back: playback, list and guide downloads, guide lookups.
        NotificationCenter.default.post(name: .fzyStopAllPlayback, object: nil)
        Library.shared.reset()
        EPGService.shared.reset()
        MatchChannelFinder.shared.clear()
        MatchesService.shared.clear()
        QualityStore.shared.clear()
        ClubCatalog.shared.clear()
        ImageLoader.shared.clear()
        URLCache.shared.removeAllCachedResponses()

        // 2. Saved state: accounts, favorites, resume, recents, settings (name, follows, match picks), Continue watching.
        WatchProgress.shared.clear()
        AppStore.shared.eraseAllData()
        if let id = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: id)   // also fzy.extAudioDelay and any other key
        }

        // 3. Caches: catalogs, guides, qualities, ESPN clubs. The folder named after the app holds the live
        //    URL caches (emptied above), so it stays.
        let fm = FileManager.default
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let keep = Bundle.main.bundleIdentifier
        for item in (try? fm.contentsOfDirectory(at: caches, includingPropertiesForKeys: nil)) ?? []
        where item.lastPathComponent != keep {
            try? fm.removeItem(at: item)
        }
    }
}
