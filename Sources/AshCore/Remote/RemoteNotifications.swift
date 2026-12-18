import Foundation

/// Recent notifications in this run of ashTerm. Each client keeps its own cursor.
public struct RemoteNotifications: Sendable {
    public struct Event: Codable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let body: String
    }

    public struct Page: Codable, Equatable, Sendable {
        public let cursor: String
        public let events: [Event]
    }

    private let generation = UUID().uuidString + ":"
    private let capacity: Int
    private var position: UInt64 = 0
    private var events: [Event] = []

    public init(capacity: Int = 128) {
        self.capacity = max(1, capacity)
    }

    public mutating func append(title: String, body: String) {
        position += 1
        events.append(Event(id: cursor, title: title, body: body))
        if events.count > capacity { events.removeFirst() }
    }

    /// A new or stale cursor starts at the current position without replaying retained events.
    public func page(after previous: String?) -> Page {
        let oldestPosition = position - UInt64(events.count)
        guard let previous, previous.hasPrefix(generation),
              let offset = UInt64(previous.dropFirst(generation.count)),
              (oldestPosition...position).contains(offset)
        else { return Page(cursor: cursor, events: []) }
        return Page(cursor: cursor, events: Array(events.dropFirst(Int(offset - oldestPosition))))
    }

    private var cursor: String { generation + String(position) }
}
