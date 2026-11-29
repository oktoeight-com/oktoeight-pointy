import AppKit
import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case general, appearance, drawing, sound, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .appearance: return "Appearance"
        case .drawing: return "Drawing"
        case .sound: return "Sound"
        case .about: return "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .appearance: return "sparkles"
        case .drawing: return "pencil.tip"
        case .sound: return "speaker.wave.2.fill"
        case .about: return "info.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .general: return Color(white: 0.55)
        case .appearance: return Color(red: 0.95, green: 0.45, blue: 0.6)
        case .drawing: return Color(red: 0.96, green: 0.58, blue: 0.2)
        case .sound: return Color(red: 0.2, green: 0.55, blue: 0.98)
        case .about: return Color(white: 0.45)
        }
    }
}

final class SettingsModel: ObservableObject {
    @Published var section: SettingsSection = .general
    @Published private var revision = 0

    /// Saves and registers a shortcut: the toggle one when the flag is true, else the clear one.
    /// Returns false, keeping the old shortcut, when another app holds the keys.
    var registerShortcut: ((Shortcut, Bool) -> Bool)?
    var onRecording: ((Bool) -> Void)?
    var updater: Updater?
    @Published var shortcutError: String?

    private var observer: Any?
    private var handsObserver: Any?

    init() {
        observer = NotificationCenter.default.addObserver(forName: Preferences.changed, object: nil, queue: .main) { [weak self] _ in
            self?.revision += 1
        }
        handsObserver = NotificationCenter.default.addObserver(forName: CustomHands.changed, object: nil, queue: .main) { [weak self] _ in
            self?.revision += 1
        }
        HandAsset.preloadThumbnails(PointerStyle.allCases.compactMap(\.assetName)) { [weak self] in
            self?.revision += 1
        }
    }

    func refresh() {
        revision += 1
    }

    /// Applies a recorded shortcut. Refuses one the other shortcut already uses, or one another app holds.
    func applyShortcut(_ s: Shortcut, toggle: Bool) -> Bool {
        let other = toggle ? Preferences.clearShortcut : Preferences.toggleShortcut
        if s.keyCode == other.keyCode && s.modifiers == other.modifiers {
            let job = toggle ? "clear the drawing" : "turn the pointer on or off"
            shortcutError = "\(s.display) is already the shortcut to \(job). Pick a different shortcut."
            return false
        }
        let ok = registerShortcut?(s, toggle) ?? false
        shortcutError = ok ? nil : "\(s.display) is already used by another app. Pick a different shortcut."
        return ok
    }

    func binding<T>(_ get: @escaping () -> T, _ set: @escaping (T) -> Void) -> Binding<T> {
        Binding(get: get, set: { value in
            set(value)
            self.revision += 1
        })
    }

    private var previewSound: TapSound?

    func warmPreview() {
        if previewSound == nil {
            previewSound = TapSound()
        }
        previewSound?.warm()
    }

    func preview(_ choice: TapSoundChoice) {
        if previewSound == nil {
            previewSound = TapSound(choice)
        }
        previewSound?.select(choice)
        previewSound?.play()
    }

    func resetAll() {
        let alert = NSAlert()
        alert.messageText = "Reset all settings?"
        alert.informativeText = "Shortcuts, toolbar pointers, size, shadow, drawing and sound go back to how they were at first. Open at login and Accessibility stay as they are."
        alert.addButton(withTitle: "Reset")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else {
            return
        }
        Preferences.resetAll()
        _ = registerShortcut?(.toggleDefault, true)
        _ = registerShortcut?(.clearDefault, false)
        shortcutError = nil
        revision += 1
    }
}
