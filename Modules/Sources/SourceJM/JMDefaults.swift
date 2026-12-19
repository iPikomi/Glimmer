import FrameCore

/// Built-in JM values, so the source works without any setup.
///
/// These are the public constants of JM's own mobile app, the same values open-source JM
/// clients ship in their code (for example JMComic-Crawler-Python's `jm_config.py`). They
/// are not anyone's personal secrets. Anything set in Settings → Sources overrides the
/// matching value here, so a change on JM's side can be patched without a new release.
enum JMDefaults {
    static let config = SourceConfig(values: [
        JMConfiguration.Key.apiSecret: .string("185Hcomic3PAPP7R"),
        JMConfiguration.Key.apiVersion: .string("2.1.15"),
        JMConfiguration.Key.settingSecretAlt: .string("18comicAPPContent"),
        JMConfiguration.Key.hostConfigURLs: .list([
            "https://rup4a04-c01.tos-ap-southeast-1.bytepluses.com/newsvr-2025.txt",
            "https://rup4a04-c02.tos-cn-hongkong.bytepluses.com/newsvr-2025.txt",
            "https://rup4a04-c03.tos-cn-beijing.bytepluses.com.cn/newsvr-2025.txt",
        ]),
        JMConfiguration.Key.hostConfigSeed: .string("diosfjckwpqpdfjkvnqQjsik"),
        JMConfiguration.Key.fallbackEndpoints: .list([
            "https://www.cdnutc.club",
            "https://www.cdnutc.cc",
            "https://www.cdngwc.net",
            "https://www.cdngwc.club",
            "https://www.cdnutc.me",
        ]),
        JMConfiguration.Key.imageHosts: .list([
            "https://cdn-msp.jmapiproxy3.cc",
            "https://cdn-msp2.jmapiproxy3.cc",
            "https://cdn-msp.jmapiproxy1.cc",
            "https://cdn-msp.jmapiproxy2.cc",
            "https://cdn-msp.jmdanjonproxy.vip",
            "https://cdn-msp2.jmdanjonproxy.vip",
        ]),
        JMConfiguration.Key.imageReferer: .string("https://18comic.vip/"),
    ])
}
