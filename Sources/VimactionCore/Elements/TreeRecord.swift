// SPDX-License-Identifier: GPL-3.0-only

/// The nodes of a tree as they are found. Each is linked to its parent at once, so that what
/// was collected so far is a complete tree at any moment of the walk.
public struct TreeRecord<Value: Sendable>: Sendable {
    public private(set) var values: [Value] = []
    public private(set) var children: [[Int]] = []

    public init() {}

    @discardableResult
    public mutating func append(_ value: Value, under parent: Int?) -> Int {
        let index = values.count
        values.append(value)
        children.append([])
        if let parent { children[parent].append(index) }
        return index
    }
}
