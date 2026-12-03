import Foundation

/// Thread-safe pure in-memory LRU cache for parsed lyrics documents (zero disk footprint).
public actor LyricsLRUCache {
    public enum Entry: Equatable, Sendable {
        case available(LyricsDocument)
        case noLyrics
    }

    private let capacity: Int
    private var storage: [String: Entry] = [:]
    private var accessOrder: [String] = []

    public init(capacity: Int = 32) {
        self.capacity = max(1, capacity)
    }

    public func get(_ key: String) -> Entry? {
        guard let entry = storage[key] else { return nil }
        touch(key)
        return entry
    }

    public func set(_ key: String, entry: Entry) {
        if storage[key] != nil {
            storage[key] = entry
            touch(key)
            return
        }
        if storage.count >= capacity, let oldest = accessOrder.first {
            accessOrder.removeFirst()
            storage.removeValue(forKey: oldest)
        }
        storage[key] = entry
        accessOrder.append(key)
    }

    public func removeAll(withPrefix prefix: String) {
        let keysToRemove = storage.keys.filter { $0.hasPrefix(prefix) }
        for key in keysToRemove {
            storage.removeValue(forKey: key)
        }
        accessOrder.removeAll { $0.hasPrefix(prefix) }
    }

    public var count: Int {
        storage.count
    }

    private func touch(_ key: String) {
        if let idx = accessOrder.firstIndex(of: key) {
            accessOrder.remove(at: idx)
        }
        accessOrder.append(key)
    }
}
