import AVFoundation
import FrameCore
import FrameStorage

/// AVAssetDownloadTask stores the encrypted segments but can leave identity-key
/// requests pointing to the original server. Resolve only this unit's local URLs.
public final class OfflineHLSKeys: NSObject, AVAssetResourceLoaderDelegate, Sendable {
    private let scope: String
    private let store: any SecretStoring

    public init(unit: UnitRef, store: any SecretStoring = SecretStore(servicePrefix: "Glimmer.offlineHLS")) {
        self.scope = unit.key
        self.store = store
    }

    public func attach(to asset: AVURLAsset) {
        asset.resourceLoader.setDelegate(self, queue: DispatchQueue(label: "Glimmer.offlineHLS"))
    }

    func save(_ data: Data, id: String) throws {
        guard data.count == 16 else { throw SourceError.parsing("HLS 播放密钥格式异常") }
        try store.write(data.base64EncodedString(), for: id, source: scope)
    }

    func remove() { try? store.deleteAll(source: scope) }

    func read(_ url: URL) throws -> Data {
        guard url.scheme == "glimmer-hls", url.host == "local",
              let value = try store.read(url.lastPathComponent, source: scope),
              let data = Data(base64Encoded: value), data.count == 16 else {
            throw SourceError.site("离线播放信息缺失，请重新下载")
        }
        return data
    }

    public func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                               shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        guard let url = request.request.url, url.scheme == "glimmer-hls" else { return false }
        do {
            let data = try read(url)
            request.contentInformationRequest?.contentLength = Int64(data.count)
            request.dataRequest?.respond(with: data)
            request.finishLoading()
        } catch { request.finishLoading(with: error) }
        return true
    }
}
