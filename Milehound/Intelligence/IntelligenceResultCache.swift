import Foundation

/// In-memory LRU for guarded model output. Keys include the facts, so new data misses naturally.
/// Nothing is written to disk.
actor IntelligenceResultCache {
    private let capacity: Int
    private var values: [String: String] = [:]
    private var order: [String] = []

    init(capacity: Int = 64) {
        self.capacity = max(capacity, 1)
    }

    func value(for key: String) -> String? {
        guard let value = values[key] else { return nil }
        touch(key)
        return value
    }

    func store(_ value: String, for key: String) {
        values[key] = value
        touch(key)
        while order.count > capacity {
            let evicted = order.removeFirst()
            values[evicted] = nil
        }
    }

    func removeAll() {
        values.removeAll()
        order.removeAll()
    }

    var count: Int { values.count }

    private func touch(_ key: String) {
        order.removeAll { $0 == key }
        order.append(key)
    }
}
