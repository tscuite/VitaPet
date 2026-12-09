import Foundation

public actor EventBus {
    public typealias EventHandler = @Sendable (AppEvent) async -> Void

    private struct Subscription: Sendable {
        let filter: @Sendable (AppEvent) -> Bool
        let handler: EventHandler
    }

    private var subscriptions: [UUID: Subscription] = [:]

    public init() {}

    public func subscribe(_ handler: @escaping EventHandler) -> UUID {
        subscribe(matching: { _ in true }, handler: handler)
    }

    public func subscribe(
        matching filter: @escaping @Sendable (AppEvent) -> Bool,
        handler: @escaping EventHandler
    ) -> UUID {
        let id = UUID()
        subscriptions[id] = Subscription(filter: filter, handler: handler)
        return id
    }

    public func unsubscribe(_ id: UUID) {
        subscriptions.removeValue(forKey: id)
    }

    public func publish(_ event: AppEvent) async {
        let matchingHandlers = subscriptions.values.filter { $0.filter(event) }.map(\.handler)

        await withTaskGroup(of: Void.self) { group in
            for handler in matchingHandlers {
                group.addTask {
                    await handler(event)
                }
            }
            await group.waitForAll()
        }
    }

    /// One task group for a whole burst. A file watcher callback can carry hundreds of paths, and
    /// publishing them one by one costs a task group, a child task and a main-actor hop each.
    public func publish(_ events: [AppEvent]) async {
        guard let first = events.first else { return }
        guard events.count > 1 else {
            await publish(first)
            return
        }

        let subscriptions = Array(subscriptions.values)
        await withTaskGroup(of: Void.self) { group in
            for subscription in subscriptions {
                group.addTask {
                    for event in events where subscription.filter(event) {
                        await subscription.handler(event)
                    }
                }
            }
            await group.waitForAll()
        }
    }
}
