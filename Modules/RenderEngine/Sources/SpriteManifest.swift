public struct SpriteManifest: Codable, Sendable {
    public let name: String
    public let version: String
    public let states: [String: StateAnimation]
    public let sounds: [String: String]?
    public let language: [String: [String]]?
    /// Omit for pixel-art filtering; set false for illustrations and other smooth art.
    public let pixelArt: Bool?

    public init(
        name: String,
        version: String,
        states: [String: StateAnimation],
        sounds: [String: String]? = nil,
        language: [String: [String]]? = nil,
        pixelArt: Bool? = nil
    ) {
        self.name = name
        self.version = version
        self.states = states
        self.sounds = sounds
        self.language = language
        self.pixelArt = pixelArt
    }

    public struct StateAnimation: Codable, Sendable {
        public let frames: [String]
        public let frameInterval: Double
        public let loop: Bool

        public init(frames: [String], frameInterval: Double, loop: Bool) {
            self.frames = frames
            self.frameInterval = frameInterval
            self.loop = loop
        }
    }
}
