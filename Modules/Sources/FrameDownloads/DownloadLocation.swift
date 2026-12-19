import Foundation
import FrameCore

/// Where downloaded files live: `Application Support/Downloads/<source>/<mediaId>/<unitId>/`,
/// excluded from iCloud backup.
public struct DownloadLocation: Sendable {
    public let root: URL

    public init(root: URL = URL.applicationSupportDirectory.appending(path: "Downloads", directoryHint: .isDirectory)) {
        self.root = root
    }

    public func directory(for unit: UnitRef) -> URL {
        root.appending(path: Self.safe(unit.media.source.rawValue), directoryHint: .isDirectory)
            .appending(path: Self.safe(unit.media.id), directoryHint: .isDirectory)
            .appending(path: Self.safe(unit.id), directoryHint: .isDirectory)
    }

    public func directory(for media: MediaRef) -> URL {
        root.appending(path: Self.safe(media.source.rawValue), directoryHint: .isDirectory)
            .appending(path: Self.safe(media.id), directoryHint: .isDirectory)
    }

    /// File name of page `index` (0-based).
    public static func pageName(_ index: Int) -> String { String(format: "%04d.jpg", index + 1) }

    public func pageURL(_ unit: UnitRef, index: Int) -> URL {
        directory(for: unit).appending(path: Self.pageName(index))
    }

    /// The downloaded video of a unit.
    public func videoURL(_ unit: UnitRef) -> URL {
        directory(for: unit).appending(path: "video.mp4")
    }

    private var home: URL { URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath() }

    func storeHLS(_ package: URL, for unit: UnitRef) throws {
        // AVFoundation may supply a /.nofollow/ file URL in the simulator.
        let raw = package.path
        let path = URL(fileURLWithPath: raw.hasPrefix("/.nofollow/") ? String(raw.dropFirst("/.nofollow".count)) : raw)
            .resolvingSymlinksInPath().path
        guard package.isFileURL, package.pathExtension == "movpkg", path.hasPrefix(home.path + "/") else {
            throw SourceError.site("无法保存离线影片位置")
        }
        let relative = String(path.dropFirst(home.path.count + 1))
        try relative.write(to: directory(for: unit).appending(path: "hls.path"), atomically: true, encoding: .utf8)
    }

    func hlsURL(_ unit: UnitRef) -> URL? {
        let file = directory(for: unit).appending(path: "hls.path")
        guard let relative = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        let package = home.appending(path: relative).resolvingSymlinksInPath()
        guard package.pathExtension == "movpkg", package.path.hasPrefix(home.path + "/"),
              FileManager.default.fileExists(atPath: package.path) else { return nil }
        return package
    }

    /// Creates the directory and marks the root as not backed up.
    func prepare(_ unit: UnitRef) throws -> URL {
        let directory = directory(for: unit)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var root = self.root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? root.setResourceValues(values)
        return directory
    }

    /// Removes the offline package and the record of where it is.
    func removeHLS(_ unit: UnitRef) {
        OfflineHLSKeys(unit: unit).remove()
        if let package = hlsURL(unit) { try? FileManager.default.removeItem(at: package) }
        try? FileManager.default.removeItem(at: directory(for: unit).appending(path: "hls.path"))
    }

    func remove(_ unit: UnitRef) {
        removeHLS(unit)
        try? FileManager.default.removeItem(at: directory(for: unit))
        // Drop the work's folder once its last unit is gone.
        let parent = directory(for: unit.media)
        if (try? FileManager.default.contentsOfDirectory(atPath: parent.path).isEmpty) == true {
            try? FileManager.default.removeItem(at: parent)
        }
    }

    /// Path components must not escape the root.
    static func safe(_ component: String) -> String {
        let cleaned = component.map { $0 == "/" || $0 == "\\" || $0 == ":" ? "_" : $0 }
        let text = String(cleaned)
        return text.isEmpty || text == "." || text == ".." ? "_" : text
    }
}
