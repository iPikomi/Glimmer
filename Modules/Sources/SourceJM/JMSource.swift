import Foundation
import FrameCore
import FrameNetwork

/// The JM comic source. All site knowledge lives in this module. It works out of the box with
/// the built-in values in `JMDefaults`; configuration applied with `apply` overrides them.
public final class JMSource: ComicProviding, ConfigurableSource, EndpointProviding, @unchecked Sendable {
    // @unchecked: all stored properties are immutable and Sendable; JMClient guards its state.
    let client: JMClient

    public init(http: HTTPClient = HTTPClient(cookies: CookieJar())) {
        client = JMClient(http: http)
        client.configure(try? JMConfiguration(SourceConfig()))
    }

    public let descriptor = SourceDescriptor(id: JMMapping.source, name: "星屑", symbol: "book.pages",
                                             kinds: [.comic], configFields: JMConfiguration.fields)

    // MARK: ConfigurableSource

    /// Applies overrides on top of the built-in values. If the overrides are invalid the source
    /// keeps working on the built-in values and the error is reported to the caller.
    public func apply(_ config: SourceConfig) throws {
        do {
            client.configure(try JMConfiguration(config))
        } catch {
            client.configure(try? JMConfiguration(SourceConfig()))
            throw error
        }
    }

    public var isConfigured: Bool { client.isConfigured }

    // MARK: MediaSource

    public func feed() async throws -> Feed {
        let json = try await client.get("promote")
        return try await mapping().feed(json.array.map(JMSectionDTO.init))
    }

    public func list(_ query: ListQuery, cursor: PageCursor?) async throws -> Page<MediaSummary> {
        guard let mode = JMMapping.ListMode(rawValue: query.id) else { throw SourceError.notFound }
        let page: Int
        let json: JSON
        let pageSize: Int
        switch mode {
        case .promote:
            page = cursor?.pageNumber ?? 0
            pageSize = 27
            json = try await client.get("promote_list", query: ["id": query.params["id"] ?? "0", "page": String(page)])
        case .weekly:
            page = cursor?.pageNumber ?? 1
            pageSize = 40
            json = try await client.get("serialization", query: [
                "date": query.params["date"] ?? String(Self.chinaWeekday()),
                "type": query.params["type"] ?? "all",
                "page": String(page),
            ])
        case .latest:
            page = cursor?.pageNumber ?? 0
            pageSize = 80
            json = try await client.get("latest", query: ["page": String(page)])
        case .ranking:
            page = cursor?.pageNumber ?? 0
            pageSize = 80
            json = try await client.get("categories/filter", query: [
                "page": String(page), "c": query.params["c"] ?? "latest", "o": query.params["o"] ?? "new",
            ])
        }
        let list = JMListDTO(json)
        let mapping = try await mapping()
        let start = mode == .weekly ? 1 : 0
        let loaded = (page - start) * pageSize + list.items.count
        let hasMore = list.items.count >= pageSize && (list.total == 0 || loaded < list.total)
        return Page(items: list.items.map(mapping.summary), next: hasMore ? .page(page + 1) : nil)
    }

    public func searchSchema() async throws -> FilterSchema { JMMapping.searchSchema }

    public func search(_ query: SearchQuery, cursor: PageCursor?) async throws -> Page<MediaSummary> {
        let keyword = query.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        let page = cursor?.pageNumber ?? 1
        guard !keyword.isEmpty else { return Page(items: [], next: nil) }
        let id = Self.comicId(keyword)
        if page == 1, let id, let detail = try? await detail(JMMapping.ref(id)) {
            return Page(items: [detail.summary], next: nil)
        }
        let order = query.selections[JMMapping.sortGroup]?.first ?? "mr"
        let result = JMSearchDTO(try await client.get("search", query: ["search_query": keyword, "page": String(page), "o": order]))
        if result.content.isEmpty, let redirect = result.redirectAid.flatMap(Self.comicId) {
            return Page(items: [try await detail(JMMapping.ref(redirect)).summary], next: nil)
        }
        let mapping = try await mapping()
        let loaded = (page - 1) * 80 + result.content.count
        let hasMore = result.content.count >= 80 && (result.total == 0 || loaded < result.total)
        return Page(items: result.content.map(mapping.summary), next: hasMore ? .page(page + 1) : nil)
    }

    public func detail(_ ref: MediaRef) async throws -> MediaDetail {
        let json = try await client.get("album", query: ["id": ref.id])
        let dto = JMDetailDTO(json)
        guard !dto.id.isEmpty else { throw SourceError.notFound }
        return try await mapping().detail(dto)
    }

    public func pages(_ unit: UnitRef) async throws -> ComicPages {
        let json = try await client.get("chapter", query: ["id": unit.id, "skip": ""])
        let dto = JMChapterImagesDTO(json)
        let configuration = try client.configuration()
        let host = try await client.endpoints.imageHost(configuration)
        return try JMMapping(imageHost: host, referer: configuration.imageReferer).pages(dto, chapterId: unit.id)
    }

    // MARK: EndpointProviding

    public func endpoints() async throws -> EndpointState {
        let configuration = try client.configuration()
        await client.endpoints.prepare(configuration)
        return await client.endpoints.api.state()
    }

    public func select(_ id: String?) async throws -> EndpointState {
        await client.endpoints.api.select(id)
        return await client.endpoints.api.state()
    }

    public func probe() async throws -> EndpointState {
        await client.endpoints.probe(try client.configuration())
    }

    // MARK: Helpers

    /// Mapping with the current image host. Lists still load when no image host is known;
    /// they just have no covers.
    func mapping() async throws -> JMMapping {
        let configuration = try client.configuration()
        let host = try? await client.endpoints.imageHost(configuration)
        return JMMapping(imageHost: host, referer: configuration.imageReferer)
    }

    /// "123", "JM123", "jm 123" → "123".
    static func comicId(_ text: String) -> String? {
        var value = text.trimmingCharacters(in: .whitespaces)
        if value.lowercased().hasPrefix("jm") { value = String(value.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
        return !value.isEmpty && value.allSatisfy(\.isASCII) && value.allSatisfy(\.isNumber) ? value : nil
    }

    /// 1 (Monday) … 7 (Sunday) in China time, as `serialization` expects.
    static func chinaWeekday(_ date: Date = Date()) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let weekday = calendar.component(.weekday, from: date) // 1 = Sunday
        return weekday == 1 ? 7 : weekday - 1
    }
}
