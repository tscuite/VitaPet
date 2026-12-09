public enum EventPersistenceStrategy: Sendable, Equatable {
    case transient
    case bufferedFileChange
    case immediate
}

public enum EventPersistencePolicy {
    public static func strategy(forSource source: String) -> EventPersistenceStrategy {
        switch source {
        // The 10 s heartbeat is a clock tick, not something the pet or the user did: one row every
        // tick (8 640 a day) both fills the store and drowns the event counts it feeds.
        case "hotkeyPressed", "timerFired":
            return .transient
        case "fileChanged":
            return .bufferedFileChange
        default:
            return .immediate
        }
    }
}
