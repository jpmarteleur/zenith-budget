public struct ActivityWriteGate: Sendable {
    public private(set) var isWriting = false
    public private(set) var requiresReload = false

    public init() {}

    public mutating func begin() -> Bool {
        guard !isWriting, !requiresReload else { return false }
        isWriting = true
        return true
    }

    public mutating func finish(requiresReload: Bool = false) {
        isWriting = false
        self.requiresReload = requiresReload
    }

    public mutating func didReload() {
        if !isWriting { requiresReload = false }
    }
}
