import Foundation

/// 文件列表持久化：~/Library/Application Support/MarkdownReader/library.json
final class LibraryStore {
    static let shared = LibraryStore()

    struct Entry: Codable, Equatable {
        var path: String
        var isFolder: Bool
    }

    let dir: URL
    private let fileURL: URL

    var entries: [Entry] = []
    var last: String?
    var tocWidth: Double?

    private struct Payload: Codable {
        var entries: [Entry]
        var last: String?
        var tocWidth: Double?
    }

    /// 旧版格式（仅文件列表），用于迁移
    private struct LegacyPayload: Codable {
        var files: [String]
        var last: String?
    }

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        dir = base.appendingPathComponent("MarkdownReader", isDirectory: true)
        fileURL = dir.appendingPathComponent("library.json")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        load()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        if let payload = try? JSONDecoder().decode(Payload.self, from: data) {
            entries = payload.entries
            last = payload.last
            tocWidth = payload.tocWidth
        } else if let legacy = try? JSONDecoder().decode(LegacyPayload.self, from: data) {
            entries = legacy.files.map { Entry(path: $0, isFolder: false) }
            last = legacy.last
            save()
        }
    }

    func save() {
        let payload = Payload(entries: entries, last: last, tocWidth: tocWidth)
        guard let data = try? JSONEncoder().encode(payload) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    func contains(_ path: String) -> Bool {
        entries.contains { $0.path == path }
    }

    /// 添加文件或文件夹（去重），返回真正新增的路径
    @discardableResult
    func add(_ paths: [String]) -> [String] {
        var added: [String] = []
        for p in paths where !contains(p) {
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: p, isDirectory: &isDir)
            entries.append(Entry(path: p, isFolder: isDir.boolValue))
            added.append(p)
        }
        if !added.isEmpty { save() }
        return added
    }

    func remove(_ path: String) {
        entries.removeAll { $0.path == path }
        if last == path { last = nil }
        save()
    }
}