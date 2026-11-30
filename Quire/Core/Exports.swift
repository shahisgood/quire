import Foundation

/// Files made to hand to the share sheet (a backup, a chat as Markdown or PDF, a picture): each in
/// a folder of its own under one place in the temporary directory, so they can be found again and
/// thrown away. They're removed when the share sheet is done with them, and whatever is left
/// (a share that was interrupted, a file copied to the clipboard) goes the next time Quire opens
/// and when everything is erased. Nothing shared stays behind on the phone for iOS to tidy up
/// whenever it gets round to it.
nonisolated enum Exports {
    static var root: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Exports", isDirectory: true)
    }

    /// Where a new file to share goes: its name, in a fresh folder.
    static func url(named name: String) throws -> URL {
        let dir = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(name)
    }

    /// Writes a file to share and says where it is.
    static func write(_ data: Data, named name: String) throws -> URL {
        let url = try url(named: name)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    /// Throws away a shared file (with the folder made for it). Only ever something under `root`.
    static func remove(_ url: URL) {
        let rootPath = root.standardizedFileURL.path
        let dir = url.deletingLastPathComponent().standardizedFileURL
        guard dir.path.hasPrefix(rootPath + "/") else { return }
        try? FileManager.default.removeItem(at: dir)
    }

    /// Throws away every file left from earlier shares.
    static func sweep() {
        try? FileManager.default.removeItem(at: root)
        // Where exports were written before they had a place of their own.
        let tmp = FileManager.default.temporaryDirectory
        try? FileManager.default.removeItem(at: tmp.appendingPathComponent("PDF", isDirectory: true))
        for f in (try? FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil)) ?? [] {
            let ext = f.pathExtension.lowercased()
            if ext == "json" || ext == "md" || (ext == "png" && f.lastPathComponent.hasPrefix("Quire image")) {
                try? FileManager.default.removeItem(at: f)
            }
        }
    }
}
