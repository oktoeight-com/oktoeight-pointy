import AppKit

struct PointerStyle: Hashable {
    let rawValue: String

    private init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    init?(rawValue: String) {
        guard PointerStyle.allCases.contains(where: { $0.rawValue == rawValue }) else {
            return nil
        }
        self.rawValue = rawValue
    }

    static let lavender = PointerStyle("lavender")
    static let glove = PointerStyle("glove")
    static let coral = PointerStyle("coral")
    static let plush = PointerStyle("plush")
    static let robot = PointerStyle("robot")

    private static let builtIn: [(id: String, title: String, ink: CGColor)] = [
        ("lavender", "Lavender toy", Ink.purple),
        ("glove", "Cursor glove", Ink.purple),
        ("coral", "Coral vinyl", Ink.red),
        ("plush", "Plush", Ink.hex(0x2F86F0)),
        ("robot", "Robot", Ink.hex(0x16A87A)),
        ("pink", "Bubblegum", Ink.hex(0xEE4F98)),
        ("blue", "Sky", Ink.hex(0x2F86F0)),
        ("mint", "Mint", Ink.hex(0x16A87A)),
        ("lemon", "Lemon", Ink.hex(0xF2B705)),
        ("black", "Midnight", Ink.hex(0x1D1D21)),
        ("chrome", "Chrome", Ink.hex(0x6B7380)),
        ("holo", "Holo", Ink.purple),
        ("fuzzy", "Fuzzy", Ink.purple),
        ("wood", "Wood", Ink.hex(0x9A5E2C)),
        ("marble", "Marble", Ink.hex(0x6B7380)),
        ("terrazzo", "Terrazzo", Ink.hex(0xF0561D)),
        ("glass", "Glass", Ink.hex(0x1597E5)),
        ("jelly", "Jelly", Ink.hex(0xA33FE6)),
        ("pastel", "Pastel", Ink.hex(0xEE4F98)),
        ("pixel", "Pixel", Ink.hex(0x1D1D21)),
        ("lowpoly", "Low poly", Ink.purple),
        ("knit", "Knit", Ink.purple),
        ("skeleton", "Skeleton", Ink.hex(0x9A5E2C)),
        ("astro", "Astronaut", Ink.hex(0x2F86F0)),
        ("space", "Space", Ink.red),
        ("monster", "Monster", Ink.hex(0x3E9E2E)),
        ("water", "Water", Ink.hex(0x1597E5)),
        ("lava", "Lava", Ink.hex(0xF0561D)),
        ("grass", "Grass", Ink.hex(0x3E9E2E)),
        ("cactus", "Cactus", Ink.hex(0x3E9E2E)),
        ("choco", "Chocolate", Ink.hex(0x9A5E2C)),
        ("cloud", "Cloud", Ink.hex(0x2F86F0)),
        ("mech", "Mech", Ink.hex(0xF0561D)),
        ("neon", "Neon", Ink.hex(0xE0309A)),
        ("leaf", "Leaf", Ink.hex(0x3E9E2E)),
        ("cookie", "Gingerbread", Ink.hex(0x9A5E2C)),
    ]

    static var builtInHands: [PointerStyle] {
        builtIn.map { PointerStyle($0.id) }
    }

    static var customHands: [PointerStyle] {
        CustomHands.all.map { PointerStyle($0.id) }
    }

    static var allCases: [PointerStyle] {
        builtInHands + customHands
    }

    var isCustom: Bool {
        CustomHands.hand(rawValue) != nil
    }

    var title: String {
        if let custom = CustomHands.hand(rawValue) {
            return custom.name
        }
        return PointerStyle.builtIn.first { $0.id == rawValue }?.title ?? rawValue
    }

    var assetName: String? {
        if isCustom {
            return rawValue
        }
        return "hand_\(rawValue)"
    }

    var inkColor: CGColor {
        if let custom = CustomHands.hand(rawValue) {
            return Ink.hex(custom.ink)
        }
        return PointerStyle.builtIn.first { $0.id == rawValue }?.ink ?? Ink.purple
    }

    private static let defaultsKey = Preferences.Key.pointerStyle.rawValue

    static var saved: PointerStyle {
        get {
            let raw = UserDefaults.standard.string(forKey: defaultsKey)
            // The laser dot is gone; anyone who used it gets the default hand.
            if raw == "dot" || raw == "laser" {
                return .lavender
            }
            if raw == "sunny" {
                return .coral
            }
            return raw.flatMap(PointerStyle.init(rawValue:)) ?? .lavender
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey) }
    }
}
