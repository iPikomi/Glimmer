/// Every CSS selector and page pattern the 月晕 source relies on. When the site changes its
/// markup, this file and the fixtures under Tests/SourceAnimeTests/Fixtures are what change.
enum Selectors {
    // Video cards. Most lists use landscape cards; the 里番 search results use portrait covers
    // that are a bare link around an image.
    static let landscapeCard = ".video-item-container"
    static let portraitCard = "div.home-rows-videos-wrapper > a"
    static let watchLink = "a[href*=watch?v=]"
    static let cardTitle = "div.title, h4.video-title, .home-rows-videos-title"
    static let cardCover = "img.main-thumb"
    static let cardDuration = ".duration"
    static let cardStats = ".stat-item"
    static let cardAuthor = ".subtitle a, .meta-author a"

    // Home page
    static let homeRows = "div#home-rows-wrapper"
    static let homeRowTitle = "horizontal-row-title"

    // Search
    static let paginationLink = "ul.pagination a"
    static let tagsModalBody = "#tags .modal-body"
    static let tagOption = "label.hentai-tags-wrapper"

    // Watch page
    static let player = "video#player"
    static let playerSource = "video#player source[src]"
    static let pageTitle = "h3#shareBtn-title"
    static let descriptionPanel = ".video-description-panel"
    static let caption = ".video-caption-text"
    static let artistName = "#video-artist-name"
    static let artistGenre = ".desktop-inline-mobile-block .hidden-xs a"
    static let tag = ".single-video-tag a"
    static let playlist = ".video-playlist-wrapper"
    static let playlistName = "#playlist-top-block h4 a"
    static let playlistCard = ".playlist-video-card"
    static let playlistKind = "#playlist-top-block h4 span"
    static let artistAvatar = "#video-user-avatar"

    // Comments (`/loadComment`, `/loadReplies`)
    static let commentStart = "#comment-start"
    static let replyStart = "div[id^=reply-start]"
    static let commentBlock = ".comment-item-block"
    static let commentText = ".comment-index-text"
    static let replySection = "div[id^=reply-section-wrapper]"
    static let loadReplies = "[class^=load-replies-btn], .load-replies-btn"
    static let commentLikes = "[id^=comment-like-form-wrapper] span"
    static let related = ".related-watch-wrap"
    static let ogTitle = "meta[property=og:title]"
    static let ogImage = "meta[property=og:image]"

    /// `const source = '…'` in the player script, used when the page lists no <source>.
    static let scriptSource = #"const\s+source\s*=\s*['"`]([^'"`]+)['"`]"#
    /// "观看次数：152.9万次  2026-12-05"
    static let viewsAndDate = #"(?:觀看次數|观看次数|Views?)\s*[:：]\s*(\S+?)\s+(\d{4}-\d{2}-\d{2})"#
    static let videoCode = #"[?&]v=(\d+)"#
    /// Signed media links end in `secure=<hash>,<unix expiry>`.
    static let secureExpiry = #"[?&]secure=[^&,]*,(\d{9,11})"#
}
