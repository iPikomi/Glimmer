import SwiftUI
import WebKit
import FrameCore
import FrameUI

/// Shows one web verification page at a time for sources behind a browser check, and retries
/// every page that was waiting on it once the user passes.
@MainActor @Observable
final class ChallengeCenter {
    struct Active: Identifiable {
        let id = UUID()
        let url: URL
        let sourceName: String
        let solver: any ChallengeSolving
    }

    private(set) var active: Active?
    private var waiting: [@MainActor () -> Void] = []
    private var cancelledAt: Date?
    private let registry: SourceRegistry
    /// After a cancel, automatic requests wait this long; a tap on "去验证" always opens.
    private let quietPeriod: TimeInterval = 60

    init(registry: SourceRegistry) { self.registry = registry }

    func request(_ request: ChallengeRequest) {
        guard let source = registry.source(request.source), let solver = source as? any ChallengeSolving else { return }
        if active != nil {
            waiting.append(request.onSolved)
            return
        }
        if request.automatic, let cancelledAt, Date().timeIntervalSince(cancelledAt) < quietPeriod { return }
        waiting = [request.onSolved]
        active = Active(url: request.url, sourceName: source.descriptor.name, solver: solver)
    }

    func finish(solved: Bool) {
        let callbacks = waiting
        waiting = []
        active = nil
        if solved {
            cancelledAt = nil
            callbacks.forEach { $0() }
        } else {
            cancelledAt = Date()
        }
    }
}

/// The verification page: the site in a web view, with its own cookie store, closed as soon
/// as a loaded page is the site rather than the check.
struct ChallengeSheet: View {
    let active: ChallengeCenter.Active
    let finish: (Bool) -> Void
    @State private var loading = true

    var body: some View {
        NavigationStack {
            ChallengeWebView(active: active, loading: $loading) { finish(true) }
                .ignoresSafeArea(edges: .bottom)
                .overlay(alignment: .top) {
                    if loading { ProgressView().padding(.top, 24) }
                }
                .safeAreaInset(edge: .top) {
                    Text("\(active.sourceName) 需要验证，完成后自动关闭。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(.bar)
                }
                .navigationTitle("网页验证")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { finish(false) }
                    }
                }
        }
        .interactiveDismissDisabled(false)
    }
}

struct ChallengeWebView: UIViewRepresentable {
    let active: ChallengeCenter.Active
    @Binding var loading: Bool
    let solved: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // A private store: nothing is left in the shared web data; cookies go to the source.
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.customUserAgent = active.solver.challengeUserAgent
        webView.navigationDelegate = context.coordinator
        webView.load(URLRequest(url: active.url))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
    }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: ChallengeWebView
        private var done = false
        private var poller: Task<Void, Never>?

        init(_ parent: ChallengeWebView) { self.parent = parent }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            parent.loading = true
        }

        /// Pages with many ads take long to finish loading, so check once a second from the
        /// moment a page starts arriving instead of waiting for didFinish. The loop ends when
        /// the check passes or the web view goes away.
        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            guard poller == nil else { return }
            poller = Task { [weak self, weak webView] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    guard let self, let webView, !self.done else { return }
                    await self.check(webView)
                }
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent.loading = false
            Task { await check(webView) }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            parent.loading = false
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            parent.loading = false
        }

        private func check(_ webView: WKWebView) async {
            guard !done,
                  let html = try? await webView.evaluateJavaScript("document.documentElement.outerHTML") as? String,
                  !html.isEmpty, !parent.active.solver.isChallengePage(html) else { return }
            let host = parent.active.url.host?.lowercased() ?? ""
            let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies().filter { cookie in
                let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                return host == domain || host.hasSuffix("." + domain)
            }
            guard !done else { return }
            done = true
            poller?.cancel()
            parent.active.solver.acceptChallengeCookies(cookies)
            parent.solved()
        }
    }
}
