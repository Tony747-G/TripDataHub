import Foundation

struct TDHExportInboxCleanupEntry: Codable, Equatable, Hashable, Sendable {
    let recordName: String
    let zoneName: String
    let accountIdentityDigest: String
}

protocol TDHExportInboxCleanupStoring: Sendable {
    func entries() async throws -> [TDHExportInboxCleanupEntry]
    func insert(_ entry: TDHExportInboxCleanupEntry) async throws
    func remove(_ entry: TDHExportInboxCleanupEntry) async throws
}

actor TDHExportInboxCleanupStore: TDHExportInboxCleanupStoring {
    private let fileURL: URL
    private let fileManager: FileManager

    init(fileURL: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        self.fileURL = fileURL ?? Self.defaultFileURL(fileManager: fileManager)
    }

    func entries() throws -> [TDHExportInboxCleanupEntry] {
        guard fileManager.fileExists(atPath: fileURL.path) else { return [] }
        return Self.sorted(try JSONDecoder().decode(
            [TDHExportInboxCleanupEntry].self,
            from: Data(contentsOf: fileURL)
        ))
    }

    func insert(_ entry: TDHExportInboxCleanupEntry) throws {
        var values = try entries()
        guard !values.contains(entry) else { return }
        values.append(entry)
        try persist(values)
    }

    func remove(_ entry: TDHExportInboxCleanupEntry) throws {
        let values = try entries().filter { $0 != entry }
        try persist(values)
    }

    private func persist(_ entries: [TDHExportInboxCleanupEntry]) throws {
        try fileManager.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try JSONEncoder().encode(Self.sorted(entries))
        try data.write(to: fileURL, options: .atomic)
    }

    private static func sorted(
        _ entries: [TDHExportInboxCleanupEntry]
    ) -> [TDHExportInboxCleanupEntry] {
        Array(Set(entries)).sorted {
            ($0.zoneName, $0.recordName, $0.accountIdentityDigest)
                < ($1.zoneName, $1.recordName, $1.accountIdentityDigest)
        }
    }

    private static func defaultFileURL(fileManager: FileManager) -> URL {
        let applicationSupport = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? fileManager.temporaryDirectory
        // The container is intentionally a compile-time constant while there is one inbox
        // container. If environments/containers multiply, this journal schema must evolve.
        return applicationSupport
            .appendingPathComponent("TDHExportInboxCleanup", isDirectory: true)
            .appendingPathComponent("committed-v1.json", isDirectory: false)
    }
}
