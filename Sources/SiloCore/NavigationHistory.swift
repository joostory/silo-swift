import Foundation

public struct NavigationHistory: Sendable {
    private var backStack: [URL] = []
    private var forwardStack: [URL] = []
    public private(set) var current: URL?

    public init(initial: URL? = nil) {
        self.current = initial?.standardizedFileURL
    }

    public var canGoBack: Bool {
        !backStack.isEmpty
    }

    public var canGoForward: Bool {
        !forwardStack.isEmpty
    }

    public mutating func visit(_ url: URL) {
        let standardized = url.standardizedFileURL
        if let existing = current {
            if existing == standardized {
                return
            }
            backStack.append(existing)
        }
        current = standardized
        forwardStack.removeAll()
    }

    @discardableResult
    public mutating func goBack() -> URL? {
        guard let previous = backStack.popLast() else { return nil }
        if let existing = current {
            forwardStack.append(existing)
        }
        current = previous
        return previous
    }

    @discardableResult
    public mutating func goForward() -> URL? {
        guard let next = forwardStack.popLast() else { return nil }
        if let existing = current {
            backStack.append(existing)
        }
        current = next
        return next
    }
}
