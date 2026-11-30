import AppKit

/// Handles pointy:// URLs and mirrors the app state to a JSON file, so launchers
/// like Raycast can drive Pointy and read what it is doing.
final class Automation {
    static let stateURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Pointy/state.json")

    private let overlay: OverlayController
    private let openSettings: () -> Void

    init(overlay: OverlayController, openSettings: @escaping () -> Void) {
        self.overlay = overlay
        self.openSettings = openSettings
        NotificationCenter.default.addObserver(forName: CustomHands.changed, object: nil, queue: .main) { [weak self] _ in
            self?.writeState()
        }
    }

    func handle(_ url: URL) {
        guard url.scheme?.lowercased() == "pointy", let command = url.host?.lowercased() else {
            return
        }
        let argument = url.pathComponents.dropFirst().first
        Log.write("url command: \(command) \(argument ?? "")")

        switch command {
        case "on":
            overlay.activate()
        case "off":
            overlay.deactivate()
        case "toggle":
            overlay.toggle()
        case "clear":
            overlay.clearInk()
        case "style":
            selectStyle(argument)
        case "whiteboard":
            setWhiteboard(argument)
        case "shortcuts":
            switch argument {
            case "on": Preferences.showShortcuts = true
            case "off": Preferences.showShortcuts = false
            default: Preferences.showShortcuts.toggle()
            }
        case "sound":
            setSound(argument)
        case "loupe":
            setLoupe(argument)
        case "settings":
            openSettings()
        default:
            Log.write("unknown url command: \(command)")
        }
    }

    private func selectStyle(_ id: String?) {
        guard let id = id, let style = PointerStyle(rawValue: id) else {
            Log.write("unknown pointer style: \(id ?? "none")")
            return
        }
        overlay.pick(style)
        overlay.activate()
    }

    /// Opens the whiteboard on the pointer's display, turning Pointy on first if needed.
    private func setWhiteboard(_ value: String?) {
        switch value {
        case "off":
            overlay.setWhiteboard(nil)
        case "toggle", nil:
            overlay.activate()
            overlay.toggleWhiteboard()
        case let name?:
            guard let style = WhiteboardStyle(rawValue: name) else {
                Log.write("unknown whiteboard: \(name)")
                return
            }
            overlay.activate()
            overlay.setWhiteboard(style)
        }
    }

    private func setSound(_ value: String?) {
        switch value {
        case "on":
            overlay.soundOn = true
        case "off":
            overlay.soundOn = false
        case "toggle", nil:
            overlay.soundOn.toggle()
        default:
            Log.write("unknown sound value: \(value ?? "")")
        }
    }

    private func setLoupe(_ value: String?) {
        switch value {
        case "on":
            overlay.setLoupe(true)
        case "off":
            overlay.setLoupe(false)
        case "toggle", nil:
            overlay.toggleLoupe()
        default:
            Log.write("unknown loupe value: \(value ?? "")")
        }
    }

    func writeState() {
        let styles: [[String: String]] = PointerStyle.allCases.map { style in
            let type = style.isCustom ? "custom" : "hand"
            return ["id": style.rawValue, "name": style.title, "type": type]
        }
        let state: [String: Any] = [
            "pid": Int(getpid()),
            "active": overlay.isActive,
            "style": overlay.style.rawValue,
            "soundOn": overlay.soundOn,
            "styles": styles,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys]) else {
            return
        }
        let dir = Automation.stateURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: Automation.stateURL, options: .atomic)
    }
}
