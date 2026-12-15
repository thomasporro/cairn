import Foundation

/// O(1) bounded least-recently-used cache backed by a doubly-linked index list.
public struct BoundedLRU<Key: Hashable, Value> {
    private struct Node {
        var key: Key
        var value: Value
        var prev: Int?
        var next: Int?
    }

    public let capacity: Int
    private var nodes: [Node?] = []
    private var freeIndices: [Int] = []
    private var indexByKey: [Key: Int] = [:]
    private var head: Int? // Most recently used
    private var tail: Int? // Least recently used

    public init(capacity: Int) {
        self.capacity = max(1, capacity)
        self.indexByKey.reserveCapacity(self.capacity)
    }

    public var count: Int { indexByKey.count }
    public var isEmpty: Bool { indexByKey.isEmpty }

    public func contains(_ key: Key) -> Bool {
        indexByKey[key] != nil
    }

    public mutating func get(_ key: Key) -> Value? {
        guard let idx = indexByKey[key], let node = nodes[idx] else { return nil }
        moveToHead(idx)
        return node.value
    }

    public mutating func set(_ key: Key, value: Value) {
        if let idx = indexByKey[key] {
            nodes[idx]?.value = value
            moveToHead(idx)
            return
        }

        if count >= capacity {
            evictTail()
        }

        let newNode = Node(key: key, value: value, prev: nil, next: head)
        let idx: Int
        if let free = freeIndices.popLast() {
            idx = free
            nodes[idx] = newNode
        } else {
            idx = nodes.count
            nodes.append(newNode)
        }

        if let oldHead = head {
            nodes[oldHead]?.prev = idx
        } else {
            tail = idx
        }
        head = idx
        indexByKey[key] = idx
    }

    @discardableResult
    public mutating func remove(_ key: Key) -> Value? {
        guard let idx = indexByKey.removeValue(forKey: key), let node = nodes[idx] else {
            return nil
        }
        unlink(idx, node: node)
        nodes[idx] = nil
        freeIndices.append(idx)
        return node.value
    }

    public mutating func removeAll() {
        nodes.removeAll(keepingCapacity: true)
        freeIndices.removeAll(keepingCapacity: true)
        indexByKey.removeAll(keepingCapacity: true)
        head = nil
        tail = nil
    }

    private mutating func moveToHead(_ idx: Int) {
        guard head != idx, let node = nodes[idx] else { return }
        unlink(idx, node: node)
        nodes[idx]?.prev = nil
        nodes[idx]?.next = head
        if let oldHead = head {
            nodes[oldHead]?.prev = idx
        } else {
            tail = idx
        }
        head = idx
    }

    private mutating func unlink(_ idx: Int, node: Node) {
        if let prev = node.prev {
            nodes[prev]?.next = node.next
        } else {
            head = node.next
        }
        if let next = node.next {
            nodes[next]?.prev = node.prev
        } else {
            tail = node.prev
        }
    }

    private mutating func evictTail() {
        guard let idx = tail, let node = nodes[idx] else { return }
        indexByKey.removeValue(forKey: node.key)
        unlink(idx, node: node)
        nodes[idx] = nil
        freeIndices.append(idx)
    }
}

/// Concurrency-safe bounded LRU cache for sharing parsed git results across tasks.
public actor AsyncLRUCache<Key: Hashable & Sendable, Value: Sendable> {
    private var storage: BoundedLRU<Key, Value>

    public init(capacity: Int) {
        self.storage = BoundedLRU(capacity: capacity)
    }

    public var capacity: Int { storage.capacity }
    public var count: Int { storage.count }

    public func get(_ key: Key) -> Value? {
        storage.get(key)
    }

    public func set(_ key: Key, value: Value) {
        storage.set(key, value: value)
    }

    public func remove(_ key: Key) {
        storage.remove(key)
    }

    public func removeAll() {
        storage.removeAll()
    }
}
