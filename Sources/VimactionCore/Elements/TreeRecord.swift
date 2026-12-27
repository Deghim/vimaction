// SPDX-License-Identifier: GPL-3.0-only

/// The nodes of a tree as they are found. Each is linked to its parent at once, so that what
/// was collected so far is a complete tree at any moment of the walk.
public struct TreeRecord<Value: Sendable>: Sendable {
    /// The deepest tree walked. A hostile one could otherwise overflow the walking thread's stack.
    public static var maximumDepth: Int { 200 }

    public private(set) var values: [Value] = []
    public private(set) var children: [[Int]] = []
    private var depths: [Int] = []

    public init() {}

    /// Returns the new node's index, or nil when it lies too deep to be recorded.
    @discardableResult
    public mutating func append(_ value: Value, under parent: Int?) -> Int? {
        let depth = parent.map { depths[$0] + 1 } ?? 0
        guard depth < Self.maximumDepth else { return nil }
        let index = values.count
        values.append(value)
        children.append([])
        depths.append(depth)
        if let parent { children[parent].append(index) }
        return index
    }
}
