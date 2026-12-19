import Foundation

/// Small generated records kept between launches (recap sentence, weekly digest). One JSON file
/// per key under Caches/Intelligence, written with complete file protection; memory first.
/// Callers store a fingerprint of the facts with each record and drop it when the facts change.
@MainActor
final class IntelligenceTextStore {
    static let shared = IntelligenceTextStore()

    private let directory: URL
    private var memory: [String: Data] = [:]

    init(directory: URL = IntelligenceTextStore.defaultDirectory) {
        self.directory = directory
    }

    nonisolated static var defaultDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Intelligence", isDirectory: true)
    }

    func value<Value: Decodable>(_ type: Value.Type, for key: String) -> Value? {
        if let data = memory[key] { return try? JSONDecoder().decode(type, from: data) }
        guard let data = try? Data(contentsOf: fileURL(for: key)) else { return nil }
        memory[key] = data
        return try? JSONDecoder().decode(type, from: data)
    }

    func store<Value: Encodable>(_ value: Value, for key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        memory[key] = data
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: fileURL(for: key), options: [.atomic, .completeFileProtection])
    }

    func remove(_ key: String) {
        memory[key] = nil
        try? FileManager.default.removeItem(at: fileURL(for: key))
    }

    /// Settings switch off, App Lock on, or the store was reset.
    func removeAll() {
        memory.removeAll()
        try? FileManager.default.removeItem(at: directory)
    }

    private func fileURL(for key: String) -> URL {
        let safe = key.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" }
        return directory.appendingPathComponent(String(safe) + ".json")
    }
}
