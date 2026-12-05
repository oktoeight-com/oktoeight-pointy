import AppKit
import Carbon.HIToolbox
import ServiceManagement

struct Shortcut: Equatable {
    var keyCode: UInt32
    var modifiers: UInt32
    var display: String

    static let toggleDefault = Shortcut(keyCode: UInt32(kVK_ANSI_H), modifiers: UInt32(controlKey | optionKey), display: "⌃⌥H")
    static let clearDefault = Shortcut(keyCode: UInt32(kVK_ANSI_X), modifiers: UInt32(controlKey | optionKey), display: "⌃⌥X")
    static let loupeDefault = Shortcut(keyCode: UInt32(kVK_ANSI_Z), modifiers: UInt32(controlKey | optionKey), display: "⌃⌥Z")
    static let whiteboardDefault = Shortcut(keyCode: UInt32(kVK_ANSI_W), modifiers: UInt32(controlKey | optionKey), display: "⌃⌥W")
    static let toolbarDefault = Shortcut(keyCode: UInt32(kVK_ANSI_T), modifiers: UInt32(controlKey | optionKey), display: "⌃⌥T")
}

/// The global shortcuts, each saved and registered on its own.
enum ShortcutKind: CaseIterable {
    case toggle, clear, loupe, whiteboard, toolbar

    /// What the shortcut does, to finish "the shortcut to …".
    var job: String {
        switch self {
        case .toggle: return "turn the pointer on or off"
        case .clear: return "clear the drawing"
        case .loupe: return "turn the loupe on or off"
        case .whiteboard: return "open or close the whiteboard"
        case .toolbar: return "hide or show the toolbar"
        }
    }

    var fallback: Shortcut {
        switch self {
        case .toggle: return .toggleDefault
        case .clear: return .clearDefault
        case .loupe: return .loupeDefault
        case .whiteboard: return .whiteboardDefault
        case .toolbar: return .toolbarDefault
        }
    }
}

enum InteractKey: String, CaseIterable {
    case option, command, control, off

    var title: String {
        switch self {
        case .option: return "⌥ Option"
        case .command: return "⌘ Command"
        case .control: return "⌃ Control"
        case .off: return "Off"
        }
    }

    var symbol: String {
        switch self {
        case .option: return "⌥"
        case .command: return "⌘"
        case .control: return "⌃"
        case .off: return ""
        }
    }

    var cgFlags: CGEventFlags {
        switch self {
        case .option: return .maskAlternate
        case .command: return .maskCommand
        case .control: return .maskControl
        case .off: return []
        }
    }
}

enum InkChoice: String, CaseIterable {
    case rainbow, red, orange, yellow, green, blue, purple, white, black

    var title: String {
        switch self {
        case .rainbow: return "Rainbow"
        case .red: return "Red"
        case .orange: return "Orange"
        case .yellow: return "Yellow"
        case .green: return "Green"
        case .blue: return "Blue"
        case .purple: return "Purple"
        case .white: return "White"
        case .black: return "Black"
        }
    }

    var color: CGColor? {
        switch self {
        case .rainbow: return nil
        case .red: return Ink.red
        case .orange: return Ink.hex(0xFF8A00)
        case .yellow: return Ink.hex(0xFFCC00)
        case .green: return Ink.hex(0x30C25A)
        case .blue: return Ink.hex(0x0A84FF)
        case .purple: return Ink.hex(0x8754F2)
        case .white: return Ink.hex(0xFFFFFF)
        case .black: return Ink.hex(0x1D1D21)
        }
    }

    func resolved(for style: PointerStyle) -> CGColor {
        color ?? style.inkColor
    }
}

/// The text tool's fonts, all built into macOS.
enum TextFont: String, CaseIterable {
    case handwriting, sans, serif

    var title: String {
        switch self {
        case .handwriting: return "Handwriting"
        case .sans: return "Sans serif"
        case .serif: return "Serif"
        }
    }

    func font(size: CGFloat) -> NSFont {
        switch self {
        case .handwriting: return NSFont(name: "Noteworthy-Bold", size: size) ?? .systemFont(ofSize: size, weight: .semibold)
        case .sans: return .systemFont(ofSize: size, weight: .semibold)
        case .serif: return NSFont(name: "Charter-Bold", size: size) ?? .systemFont(ofSize: size, weight: .semibold)
        }
    }
}

enum Preferences {
    static let changed = Notification.Name("PointyPreferencesChanged")

    /// The UserDefaults key of every setting. Resetting all settings removes each one.
    enum Key: String, CaseIterable {
        case toggleShortcut = "shortcut.toggle"
        case clearShortcut = "shortcut.clear"
        case loupeShortcut = "shortcut.loupe"
        case whiteboardShortcut = "shortcut.whiteboard"
        case toolbarShortcut = "shortcut.toolbar"
        case pointerSize, showShadow, fadeSeconds, penSize, trailDelay, trailSpeed, swingHeight, tapRing, screenshotFolder
        case handSound = "sound.hands"
        case tapSound, interactKeepsHand, pointerMode, turnOnAtLaunch, doubleShiftClickThrough, interactKey
        case inkChoice, showToolbar, showMenuBarIcon, showInkButton, pointerStyle
        case restFade, restFadeSeconds, handInScreenshots, textFont, shapeTool, whiteboardStyle, showShortcuts
        case hideWhileScrolling
        case loupeMagnification, loupeSize
    }

    /// Registers the defaults that aren't false or empty the first time a setting is read.
    private static let defaults: UserDefaults = {
        let defaults = UserDefaults.standard
        defaults.register(defaults: [
            Key.pointerSize.rawValue: Double(defaultPointerSize),
            Key.showShadow.rawValue: true,
            Key.fadeSeconds.rawValue: 3.0,
            Key.penSize.rawValue: 1.0,
            Key.trailDelay.rawValue: 0.6,
            Key.trailSpeed.rawValue: 2000.0,
            Key.handSound.rawValue: true,
            Key.doubleShiftClickThrough.rawValue: true,
            Key.showToolbar.rawValue: true,
            Key.showMenuBarIcon.rawValue: true,
            Key.showInkButton.rawValue: true,
            Key.restFade.rawValue: true,
            Key.swingHeight.rawValue: 1.0,
            Key.tapRing.rawValue: true,
            Key.restFadeSeconds.rawValue: 3.0,
            Key.hideWhileScrolling.rawValue: true,
            Key.loupeMagnification.rawValue: 2.0,
            Key.loupeSize.rawValue: 0.16,
        ])
        return defaults
    }()

    static var toggleShortcut: Shortcut {
        get { loadShortcut(.toggleShortcut) ?? .toggleDefault }
        set { saveShortcut(newValue, .toggleShortcut) }
    }

    static var clearShortcut: Shortcut {
        get { loadShortcut(.clearShortcut) ?? .clearDefault }
        set { saveShortcut(newValue, .clearShortcut) }
    }

    static var loupeShortcut: Shortcut {
        get { loadShortcut(.loupeShortcut) ?? .loupeDefault }
        set { saveShortcut(newValue, .loupeShortcut) }
    }

    static var whiteboardShortcut: Shortcut {
        get { loadShortcut(.whiteboardShortcut) ?? .whiteboardDefault }
        set { saveShortcut(newValue, .whiteboardShortcut) }
    }

    static var toolbarShortcut: Shortcut {
        get { loadShortcut(.toolbarShortcut) ?? .toolbarDefault }
        set { saveShortcut(newValue, .toolbarShortcut) }
    }

    static func shortcut(_ kind: ShortcutKind) -> Shortcut {
        switch kind {
        case .toggle: return toggleShortcut
        case .clear: return clearShortcut
        case .loupe: return loupeShortcut
        case .whiteboard: return whiteboardShortcut
        case .toolbar: return toolbarShortcut
        }
    }

    static func setShortcut(_ s: Shortcut, _ kind: ShortcutKind) {
        switch kind {
        case .toggle: toggleShortcut = s
        case .clear: clearShortcut = s
        case .loupe: loupeShortcut = s
        case .whiteboard: whiteboardShortcut = s
        case .toolbar: toolbarShortcut = s
        }
    }

    /// How many times the loupe magnifies, within `Loupe.magnificationRange`.
    static let loupeSizeRange: ClosedRange<Double> = 0.08...0.25
    /// The loupe's radius as a fraction of the screen height.
    static var loupeSize: Double {
        get { double(.loupeSize) }
        set { set(newValue, .loupeSize) }
    }

    static var loupeMagnification: Double {
        get { double(.loupeMagnification) }
        set { set(newValue, .loupeMagnification) }
    }

    static let pointerSizeRange: ClosedRange<CGFloat> = 0.08...0.20
    /// The hand's length as a fraction of the screen height.
    static let defaultPointerSize: CGFloat = 0.13

    static var pointerSize: CGFloat {
        get { CGFloat(double(.pointerSize)) }
        set { set(Double(newValue), .pointerSize) }
    }

    static var showShadow: Bool {
        get { bool(.showShadow) }
        set { set(newValue, .showShadow) }
    }

    static var fadeSeconds: Double {
        get { double(.fadeSeconds) }
        set { set(newValue, .fadeSeconds) }
    }

    /// Line width as a multiple of the default.
    static var penSize: Double {
        get { double(.penSize) }
        set { set(newValue, .penSize) }
    }

    /// The `fadeSeconds` value that makes lines trail the pen instead of fading as a whole.
    static let trailFade: Double = -1

    enum Fade: Equatable {
        case after(Double), keep, trail
    }

    /// How finished lines go, from `fadeSeconds`: 0 keeps them, `trailFade` trails the pen,
    /// anything else fades them after that many seconds.
    static var fade: Fade {
        let seconds = fadeSeconds
        return seconds == 0 ? .keep : seconds < 0 ? .trail : .after(seconds)
    }

    static let trailDelayRange: ClosedRange<Double> = 0.2...2

    /// Seconds from releasing a line until the trail starts erasing it.
    static var trailDelay: Double {
        get { double(.trailDelay) }
        set { set(newValue, .trailDelay) }
    }

    /// How fast the trail erases, in points per second.
    static var trailSpeed: Double {
        get { double(.trailSpeed) }
        set { set(newValue, .trailSpeed) }
    }

    static var handSound: Bool {
        get { bool(.handSound) }
        set { set(newValue, .handSound) }
    }

    static var tapSound: TapSoundChoice {
        get { defaults.string(forKey: Key.tapSound.rawValue).flatMap(TapSoundChoice.init(rawValue:)) ?? .thock }
        set { set(newValue.rawValue, .tapSound) }
    }

    static var interactKeepsHand: Bool {
        get { bool(.interactKeepsHand) }
        set { set(newValue, .interactKeepsHand) }
    }

    /// Pointer mode: the hand is the everyday cursor and clicks reach apps; holding the interact key taps and draws.
    static var pointerMode: Bool {
        get { bool(.pointerMode) }
        set { set(newValue, .pointerMode) }
    }

    static var turnOnAtLaunch: Bool {
        get { bool(.turnOnAtLaunch) }
        set { set(newValue, .turnOnAtLaunch) }
    }

    static var doubleShiftClickThrough: Bool {
        get { bool(.doubleShiftClickThrough) }
        set { set(newValue, .doubleShiftClickThrough) }
    }

    static var interactKey: InteractKey {
        get { defaults.string(forKey: Key.interactKey.rawValue).flatMap(InteractKey.init(rawValue:)) ?? .option }
        set { set(newValue.rawValue, .interactKey) }
    }

    static var inkChoice: InkChoice {
        get { defaults.string(forKey: Key.inkChoice.rawValue).flatMap(InkChoice.init(rawValue:)) ?? .rainbow }
        set { set(newValue.rawValue, .inkChoice) }
    }

    /// In pointer mode, the hand fades out after the mouse rests this long, and back in when it moves.
    /// Fades the hand while the page scrolls under it, until the mouse moves.
    static var hideWhileScrolling: Bool {
        get { bool(.hideWhileScrolling) }
        set { set(newValue, .hideWhileScrolling) }
    }

    static var restFade: Bool {
        get { bool(.restFade) }
        set { set(newValue, .restFade) }
    }

    static var restFadeSeconds: Double {
        get { double(.restFadeSeconds) }
        set { set(newValue, .restFadeSeconds) }
    }

    /// During a screenshot the real cursor comes back for the crosshair; this keeps the hand on screen too.
    static var handInScreenshots: Bool {
        get { bool(.handInScreenshots) }
        set { set(newValue, .handInScreenshots) }
    }

    static var textFont: TextFont {
        get { defaults.string(forKey: Key.textFont.rawValue).flatMap(TextFont.init(rawValue:)) ?? .handwriting }
        set { set(newValue.rawValue, .textFont) }
    }

    /// The text tool's size follows the pen size: about 22, 32 and 44 points.
    static var textSize: CGFloat { (32 * CGFloat(penSize).squareRoot()).rounded() }

    /// The shape the toolbar's shape button draws: a rectangle or an ellipse.
    static var shapeTool: InkTool {
        get { defaults.string(forKey: Key.shapeTool.rawValue) == "ellipse" ? .ellipse : .rectangle }
        set { set(newValue == .ellipse ? "ellipse" : "rectangle", .shapeTool) }
    }

    /// The whiteboard last opened, which the shortcut and links open again.
    static var whiteboardStyle: WhiteboardStyle {
        get { defaults.string(forKey: Key.whiteboardStyle.rawValue).flatMap(WhiteboardStyle.init(rawValue:)) ?? .white }
        set { set(newValue.rawValue, .whiteboardStyle) }
    }

    static var showToolbar: Bool {
        get { bool(.showToolbar) }
        set { set(newValue, .showToolbar) }
    }

    /// Whether the Pointy icon is in the menu bar. When it is hidden, opening the app again shows Settings.
    static var showMenuBarIcon: Bool {
        get { bool(.showMenuBarIcon) }
        set { set(newValue, .showMenuBarIcon) }
    }

    /// How high a tap swings the stick before it comes down onto the spot: 0 presses straight down.
    static var swingHeight: Double {
        get { double(.swingHeight) }
        set { set(newValue, .swingHeight) }
    }
    static let swingHeights: [(title: String, height: Double)] = [
        ("Off", 0), ("Low", 0.5), ("Medium", 1), ("High", 1.6), ("Very high", 2.4),
    ]

    /// A ring spreads out where a tap lands, so taps show in recordings.
    static var tapRing: Bool {
        get { bool(.tapRing) }
        set { set(newValue, .tapRing) }
    }

    /// Where the toolbar's Save screenshot puts its pictures: the Desktop unless changed.
    static var screenshotFolder: URL {
        get {
            defaults.string(forKey: Key.screenshotFolder.rawValue).map { URL(fileURLWithPath: $0, isDirectory: true) }
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
        }
        set { set(newValue.path, .screenshotFolder) }
    }

    /// Shortcuts and modifier-clicks show in a pill above the toolbar while the pointer is on.
    static var showShortcuts: Bool {
        get { bool(.showShortcuts) }
        set { set(newValue, .showShortcuts) }
    }

    static var showInkButton: Bool {
        get { bool(.showInkButton) }
        set { set(newValue, .showInkButton) }
    }

    static var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                Log.write("launch at login change failed: \(error.localizedDescription)")
            }
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }

    static func resetAll() {
        for key in Key.allCases {
            defaults.removeObject(forKey: key.rawValue)
        }
        NotificationCenter.default.post(name: changed, object: nil)
    }

    private static func bool(_ key: Key) -> Bool {
        defaults.bool(forKey: key.rawValue)
    }

    private static func double(_ key: Key) -> Double {
        defaults.double(forKey: key.rawValue)
    }

    private static func set(_ value: Any, _ key: Key) {
        defaults.set(value, forKey: key.rawValue)
        NotificationCenter.default.post(name: changed, object: nil)
    }

    private static func loadShortcut(_ key: Key) -> Shortcut? {
        guard let d = defaults.dictionary(forKey: key.rawValue),
              let code = d["keyCode"] as? Int, let mods = d["modifiers"] as? Int, let label = d["display"] as? String else {
            return nil
        }
        return Shortcut(keyCode: UInt32(code), modifiers: UInt32(mods), display: label)
    }

    private static func saveShortcut(_ s: Shortcut, _ key: Key) {
        set(["keyCode": Int(s.keyCode), "modifiers": Int(s.modifiers), "display": s.display], key)
    }
}
