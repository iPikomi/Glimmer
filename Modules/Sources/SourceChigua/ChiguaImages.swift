import Foundation
import FrameCore
import WebKit

extension ChiguaSource: ImageDataProviding {
    public func imageData(for url: URL) async throws -> Data {
        try await ChiguaImages.shared.load(url, origin: await routes.origin)
    }
}

/// Render one image with the site's own public image widget. Never load an
/// article, share browser state, expose native message handlers or follow links.
@MainActor
final class ChiguaImages: NSObject, WKNavigationDelegate {
    static let shared = ChiguaImages()
    private let store = WKWebsiteDataStore.nonPersistent()
    // A poster and its blurred background can ask for different resolutions
    // of the same resource simultaneously. Render the original only once.
    private var pending: [URL: Task<Data, any Error>] = [:]
    private var initialLoads: [ObjectIdentifier: URL] = [:]
    private var active = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    nonisolated static func accepts(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == "pic.ksfwni.cn" && url.port == nil &&
        url.user == nil && url.password == nil && url.query == nil && url.fragment == nil &&
        url.absoluteString.wholeMatch(of: #/https://pic\.ksfwni\.cn/[a-zA-Z0-9_./-]+/#) != nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        let url = action.request.url
        guard action.targetFrame?.isMainFrame == true, action.navigationType == .other,
              let origin = initialLoads.removeValue(forKey: ObjectIdentifier(webView)),
              url == origin || url?.absoluteString == "about:blank" else { return .cancel }
        return .allow
    }

    func load(_ url: URL, origin: URL) async throws -> Data {
        guard Self.accepts(url) else { throw SourceError.notFound }
        if let task = pending[url] { return try await task.value }
        let task = Task { try await render(url, origin: origin) }
        pending[url] = task
        defer { pending[url] = nil }
        return try await task.value
    }

    private func render(_ url: URL, origin: URL) async throws -> Data {
        if active < 3 { active += 1 }
        else { await withCheckedContinuation { waiting.append($0) } }
        defer {
            if waiting.isEmpty { active -= 1 }
            else { waiting.removeFirst().resume() }
        }
        try Task.checkCancellation()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = store
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 360, height: 480), configuration: config)
        view.navigationDelegate = self
        initialLoads[ObjectIdentifier(view)] = origin
        defer {
            initialLoads.removeValue(forKey: ObjectIdentifier(view))
            view.stopLoading()
        }
        let script = origin.absoluteString + "usr/themes/Mirages/js/7.10.0/image.20261030.min.js"
        view.loadHTMLString("""
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src \(script); img-src blob: data: https://pic.ksfwni.cn; style-src 'unsafe-inline'; connect-src https://pic.ksfwni.cn blob:; worker-src blob:; base-uri 'none'; form-action 'none'">
        <article class="post"><div class="post-content" itemprop="articleBody"><p>
        <img z-image-loader-url="\(url.absoluteString)" width="300" height="200">
        </p></div></article><script src="\(script)?v=20261030" integrity="sha256-nTCiMv4vpodLYbOl6u7k9AMZu3Rw1AA9c0XlTGWx9xc="></script>
        """, baseURL: origin)
        for _ in 0..<60 {
            try await Task.sleep(for: .milliseconds(200))
            guard !view.isLoading else { continue }
            let body = """
            const image = document.images[0];
            if (!image?.naturalWidth || !image.src.startsWith('blob:')) return '';
            const width = image.naturalWidth, height = image.naturalHeight;
            if (!height || width * height > 24000000) return '';
            const canvas = document.createElement('canvas');
            canvas.width = width;
            canvas.height = height;
            canvas.getContext('2d').drawImage(image, 0, 0);
            return canvas.toDataURL('image/jpeg', 0.95).split(',')[1];
            """
            let value: Any? = try await view.callAsyncJavaScript(body, arguments: [:], in: nil, contentWorld: .defaultClient)
            if let result = value as? String,
               !result.isEmpty, let bytes = Data(base64Encoded: result) { return bytes }
        }
        throw SourceError.timeout
    }
}
