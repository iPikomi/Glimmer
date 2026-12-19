import Foundation

/// A comic in lists, search results and home sections.
struct JMComicDTO: Equatable {
    var id: String
    var name: String
    var author: String
    var description: String
    var image: String
    var tags: [String]
    var categories: [String]

    init(_ json: JSON) {
        id = json["id"].string
        name = json["name"].string
        author = json["author"].strings.joined(separator: " / ")
        description = json["description"].string
        image = json["image"].string
        tags = json["tags"].strings
        var categories: [String] = []
        for title in [json["category"]["title"].string, json["category_sub"]["title"].string] where !title.isEmpty {
            if !categories.contains(title) { categories.append(title) }
        }
        self.categories = categories
    }
}

/// One section of `promote` (the home feed).
struct JMSectionDTO {
    var id: String
    var title: String
    var slug: String
    var type: String
    var filterValue: String
    var content: [JMComicDTO]

    init(_ json: JSON) {
        id = json["id"].string
        title = json["title"].string
        slug = json["slug"].string
        type = json["type"].string
        filterValue = json["filter_val"].string
        content = json["content"].array.map(JMComicDTO.init)
    }
}

struct JMSearchDTO {
    var total: Int
    var redirectAid: String?
    var content: [JMComicDTO]

    init(_ json: JSON) {
        total = json["total"].int
        redirectAid = json["redirect_aid"].optionalString
        content = json["content"].array.map(JMComicDTO.init)
    }
}

struct JMChapterDTO: Equatable {
    var id: String
    var name: String
    var sort: String

    init(_ json: JSON) {
        id = json["id"].string
        name = json["name"].string
        sort = json["sort"].string
    }
}

struct JMRelatedDTO {
    var id: String
    var name: String
    var author: [String]
    var categories: [String]

    init(_ json: JSON) {
        id = json["id"].string
        name = json["name"].string
        author = json["author"].strings
        categories = [json["category"]["title"].string, json["category_sub"]["title"].string].filter { !$0.isEmpty }
    }
}

/// `album`: the detail of one comic.
struct JMDetailDTO {
    var id: String
    var name: String
    var description: String
    var image: String
    var authors: [String]
    var tags: [String]
    var actors: [String]
    var works: [String]
    var totalViews: Int
    var likes: Int
    var commentTotal: Int
    var totalPhotos: Int
    var isFavorite: Bool
    var related: [JMRelatedDTO]
    var series: [JMChapterDTO]

    init(_ json: JSON) {
        id = json["id"].string
        name = json["name"].string
        description = json["description"].string
        image = json["image"].string
        authors = json["author"].strings
        tags = json["tags"].strings
        actors = json["actors"].strings
        works = json["works"].strings
        totalViews = json["total_views"].int
        likes = json["likes"].int
        commentTotal = json["comment_total"].int
        totalPhotos = json["total_photos"].int
        isFavorite = json["is_favorite"].bool
        related = json["related_list"].array.map(JMRelatedDTO.init)
        series = json["series"].array.map(JMChapterDTO.init)
    }
}

/// `chapter`: the page images of one chapter.
struct JMChapterImagesDTO {
    var id: String
    var images: [String]

    init(_ json: JSON) {
        id = json["id"].string
        images = json["images"].strings
    }
}

/// `promote_list`, `serialization`, `latest`, `categories/filter`: lists of comics
/// under different keys.
struct JMListDTO {
    var total: Int
    var items: [JMComicDTO]

    init(_ json: JSON) {
        if !json.isObject {
            total = 0
            items = json.array.map(JMComicDTO.init)
            return
        }
        total = json["total"].int
        let list = json["list"].array
        items = (list.isEmpty ? json["content"].array : list).map(JMComicDTO.init)
    }
}
