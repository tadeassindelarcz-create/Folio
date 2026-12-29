import Foundation

/// Keeps the library on disk as one JSON file, with a copy for each day it was changed.
public struct LibraryStore: Sendable {
    public enum Problem: Error, Equatable, Sendable {
        /// The file is there but cannot be read.
        case damaged
        /// The file was saved by a newer version of the app.
        case newer
    }

    public struct Backup: Identifiable, Hashable, Sendable {
        public var url: URL
        public var day: Day
        public var id: URL { url }
    }

    public static let backupLimit = 30

    public let folder: URL

    public init(folder: URL = LibraryStore.defaultFolder) { self.folder = folder }

    public static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: "Folio", directoryHint: .isDirectory)
    }

    public var file: URL { folder.appending(path: "Library.json") }
    private var backupFolder: URL { folder.appending(path: "Backups", directoryHint: .isDirectory) }

    // MARK: Reading and writing

    /// The saved library, or an empty one when nothing was saved yet.
    public func load() throws -> Library {
        guard FileManager.default.fileExists(atPath: file.path) else { return Library() }
        return try Self.decode(Data(contentsOf: file))
    }

    public func save(_ library: Library, now: Date = Date()) throws {
        let files = FileManager.default
        // Only the owner of the Mac account can look inside.
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try backUp(day: Day(now))
        try Self.encode(library).write(to: file, options: .atomic)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    public static func encode(_ library: Library) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(library)
    }

    public static func decode(_ data: Data) throws -> Library {
        struct Header: Decodable { var version: Int }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let header = try? decoder.decode(Header.self, from: data) else { throw Problem.damaged }
        guard header.version <= Library.currentVersion else { throw Problem.newer }
        do { return try decoder.decode(Library.self, from: data) } catch { throw Problem.damaged }
    }

    // MARK: Backups

    /// The newest first.
    public var backups: [Backup] {
        let names = (try? FileManager.default.contentsOfDirectory(at: backupFolder, includingPropertiesForKeys: nil)) ?? []
        return names.compactMap { url -> Backup? in
            let parts = url.deletingPathExtension().lastPathComponent.split(separator: " ")
            guard url.pathExtension == "json", parts.count == 2, parts[0] == "Library" else { return nil }
            let numbers = parts[1].split(separator: "-").compactMap { Int($0) }
            guard numbers.count == 3 else { return nil }
            return Backup(url: url, day: Day(year: numbers[0], month: numbers[1], day: numbers[2]))
        }.sorted { $0.day > $1.day }
    }

    /// Keeps the file as it was before the first change of a day.
    private func backUp(day: Day) throws {
        let files = FileManager.default
        let target = backupFolder.appending(path: "Library \(day.text).json")
        guard files.fileExists(atPath: file.path), !files.fileExists(atPath: target.path) else { return }
        try files.createDirectory(at: backupFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try files.copyItem(at: file, to: target)
        for old in backups.dropFirst(Self.backupLimit) { try? files.removeItem(at: old.url) }
    }

    /// Moves an unreadable file out of the way, so that nothing is lost when a new one is saved.
    @discardableResult
    public func setAsideDamagedFile(now: Date = Date()) throws -> URL {
        let seconds = Int(now.timeIntervalSince1970)
        let target = folder.appending(path: "Library unreadable \(Day(now).text) \(seconds).json")
        try FileManager.default.moveItem(at: file, to: target)
        return target
    }
}

extension Day {
    /// The day as "2025-01-31".
    public var text: String {
        let (year, month, day) = civil
        func padded(_ number: Int, _ width: Int) -> String { String(repeating: "0", count: max(0, width - String(number).count)) + String(number) }
        return "\(padded(year, 4))-\(padded(month, 2))-\(padded(day, 2))"
    }
}
