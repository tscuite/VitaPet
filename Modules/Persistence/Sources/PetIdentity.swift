import Foundation

public struct PetIdentity: Codable, Sendable, Identifiable, Equatable {
    public let id: UUID
    public var name: String
    public var spritePack: String
    public var size: Double
    public var gender: String
    public var age: String
    public var personality: String
    public var hobbies: String
    public var positionX: Double
    public var positionY: Double
    public var happiness: Int

    // Instance-level overrides (nil = use template default)
    public var customLanguage: [String: [String]]?
    public var soundEnabled: Bool?
    public var soundVolume: Float?
    /// Coat of the live 3D cat (one of PetScene.siameseSkinIDs); nil while the pack is not 3D.
    public var siameseSkin: String?
    /// nil = never toggled, which shows the pet. Only an explicit false hides it across launches.
    public var visible: Bool?
    /// KuroCat's desk knobs, per pet: "full"/"compact", the board facing the cat, headset, collar.
    public var keyboardLayout: String?
    public var keyboardFacing: String?
    public var headset: Bool?
    public var collar: String?

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case spritePack
        case size
        case siameseSkin
        case visible
        case keyboardLayout
        case keyboardFacing
        case headset
        case collar
        case gender
        case age
        case personality
        case hobbies
        case positionX
        case positionY
        case happiness
        case customLanguage
        case soundEnabled
        case soundVolume
    }

    public init(
        id: UUID,
        name: String,
        spritePack: String,
        size: Double,
        gender: String = "neutral",
        age: String = "",
        personality: String = "",
        hobbies: String = "",
        positionX: Double,
        positionY: Double,
        happiness: Int = 50,
        siameseSkin: String? = nil,
        visible: Bool? = nil
    ) {
        self.id = id
        self.name = name
        self.spritePack = spritePack
        self.size = size
        self.siameseSkin = siameseSkin
        self.visible = visible
        self.gender = gender
        self.age = age
        self.personality = personality
        self.hobbies = hobbies
        self.positionX = positionX
        self.positionY = positionY
        self.happiness = max(0, min(100, happiness))
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        spritePack = try container.decode(String.self, forKey: .spritePack)
        size = try container.decode(Double.self, forKey: .size)
        gender = try container.decodeIfPresent(String.self, forKey: .gender) ?? "neutral"
        age = try container.decodeIfPresent(String.self, forKey: .age) ?? ""
        personality = try container.decodeIfPresent(String.self, forKey: .personality) ?? ""
        hobbies = try container.decodeIfPresent(String.self, forKey: .hobbies) ?? ""
        positionX = try container.decode(Double.self, forKey: .positionX)
        positionY = try container.decode(Double.self, forKey: .positionY)
        happiness = max(0, min(100, try container.decodeIfPresent(Int.self, forKey: .happiness) ?? 50))
        customLanguage = try container.decodeIfPresent([String: [String]].self, forKey: .customLanguage)
        soundEnabled = try container.decodeIfPresent(Bool.self, forKey: .soundEnabled)
        soundVolume = try container.decodeIfPresent(Float.self, forKey: .soundVolume)
        siameseSkin = try container.decodeIfPresent(String.self, forKey: .siameseSkin)
        visible = try container.decodeIfPresent(Bool.self, forKey: .visible)
        keyboardLayout = try container.decodeIfPresent(String.self, forKey: .keyboardLayout)
        keyboardFacing = try container.decodeIfPresent(String.self, forKey: .keyboardFacing)
        headset = try container.decodeIfPresent(Bool.self, forKey: .headset)
        collar = try container.decodeIfPresent(String.self, forKey: .collar)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(spritePack, forKey: .spritePack)
        try container.encode(size, forKey: .size)
        try container.encode(gender, forKey: .gender)
        try container.encode(age, forKey: .age)
        try container.encode(personality, forKey: .personality)
        try container.encode(hobbies, forKey: .hobbies)
        try container.encode(positionX, forKey: .positionX)
        try container.encode(positionY, forKey: .positionY)
        try container.encode(happiness, forKey: .happiness)
        try container.encodeIfPresent(customLanguage, forKey: .customLanguage)
        try container.encodeIfPresent(soundEnabled, forKey: .soundEnabled)
        try container.encodeIfPresent(soundVolume, forKey: .soundVolume)
        try container.encodeIfPresent(siameseSkin, forKey: .siameseSkin)
        try container.encodeIfPresent(visible, forKey: .visible)
        try container.encodeIfPresent(keyboardLayout, forKey: .keyboardLayout)
        try container.encodeIfPresent(keyboardFacing, forKey: .keyboardFacing)
        try container.encodeIfPresent(headset, forKey: .headset)
        try container.encodeIfPresent(collar, forKey: .collar)
    }

    public static func defaultPet() -> PetIdentity {
        PetIdentity(
            id: UUID(),
            name: "Cat",
            spritePack: "PixelCat",
            size: 96,
            positionX: 120,
            positionY: 120
        )
    }
}
