import Foundation

/// Built-in public values for the 月晕 source. They are the site's public addresses, not
/// user secrets. When the site moves, the maintainer updates them here and ships a release.
enum HanimeDefaults {
    /// Interchangeable mirrors with the same anime catalog, preferred first.
    /// javchu.com runs the same software but serves a live-action catalog, so it is not here.
    static let hosts = ["hanime1.me", "hanime1.com", "hanimeone.me"]

    /// Cloudflare ties its clearance cookie to the user agent, so every request and the
    /// verification web page must use this same string.
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 "
        + "(KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    /// The site answers in Simplified Chinese for this.
    static let acceptLanguage = "zh-CN,zh-Hans;q=0.9"

    static let accept = "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8"
}
