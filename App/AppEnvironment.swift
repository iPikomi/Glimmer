import Foundation
import Observation
import FrameCore
import FrameNetwork
import FrameStorage
import FrameImages
import FrameDownloads
import FeatureSettings
import SourceJM
import SourceMock
import SourceAnime
import SourceMissAV
import SourceTangxin
import SourceChigua

/// Composition root: creates the sources, stores and services. No business logic lives here.
/// Sources run on their built-in constants; the maintainer updates those in code for each release.
@MainActor @Observable
final class AppEnvironment {
    /// Every source, including the sample one, for detail pages, history and downloads.
    let registry: SourceRegistry
    /// Sources shown in browse and search when the sample source is off.
    let primarySources: SourceRegistry
    let images: ImagePipeline
    let library: LibraryStore
    let downloads: DownloadManager
    let resolver: OfflineFirstResolver
    let challenges: ChallengeCenter

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let jm = JMSource(http: HTTPClient(cookies: CookieJar(fileURL: support.appendingPathComponent("Cookies/jm.json"))))
        let anime = HanimeSource(http: HTTPClient(cookies: CookieJar(fileURL: support.appendingPathComponent("Cookies/hanime.json"))))
        let missav = MissAVSource(http: HTTPClient(cookies: CookieJar(fileURL: support.appendingPathComponent("Cookies/missav.json"))))
        let tangxin = TangxinSource()
        let chigua = ChiguaSource()
        registry = SourceRegistry([jm, anime, missav, tangxin, chigua, MockSource()])
        primarySources = SourceRegistry([jm, anime, missav, tangxin, chigua])
        images = ImagePipeline(providers: [ChiguaSource.id: chigua])
        library = LibraryStore()
        downloads = DownloadManager(registry: registry, library: library, pipeline: images)
        resolver = OfflineFirstResolver(registry: registry, library: library, location: downloads.location)
        challenges = ChallengeCenter(registry: registry)
        Self.removeLegacyOverrides(registry)
        Self.removeSavedLogins(registry)
    }

    /// The app no longer signs in to sources. Delete passwords and sessions that earlier
    /// versions kept in the Keychain, once.
    private static func removeSavedLogins(_ registry: SourceRegistry) {
        let key = "savedLoginsRemoved"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        for source in registry.sources { try? AccountStore(source: source.descriptor.id).clear() }
        UserDefaults.standard.set(true, forKey: key)
    }

    /// Earlier versions let users import overrides for a source's built-in constants. That page
    /// is gone, so drop anything left behind once; otherwise it could never be cleared.
    private static func removeLegacyOverrides(_ registry: SourceRegistry) {
        let key = "legacySourceOverridesRemoved"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        let repository = SourceConfigRepository()
        for source in registry.sources { try? repository.clear(source.descriptor) }
        UserDefaults.standard.set(true, forKey: key)
    }
}
