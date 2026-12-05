import AppKit
import ApplicationServices
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            page
        }
        .ignoresSafeArea()
        .frame(minWidth: 760, minHeight: 540)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(SettingsSection.allCases) { section in
                SidebarRow(section: section, selected: model.section == section) {
                    model.section = section
                }
            }
            Spacer()
            HStack(spacing: 8) {
                if let icon = NSImage.appIcon {
                    Image(nsImage: icon).resizable().frame(width: 22, height: 22)
                }
                Text("Pointy").font(.system(size: 12, weight: .semibold))
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 16)
        }
        .padding(.top, 52)
        .padding(.horizontal, 10)
        .frame(width: 210)
        .frame(maxHeight: .infinity)
        .background(VisualEffect(material: .sidebar))
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text(model.section.title)
                    .font(.system(size: 22, weight: .bold))
                    .padding(.top, 6)
                content
            }
            .padding(.horizontal, 28)
            .padding(.top, 48)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private var content: some View {
        switch model.section {
        case .general: GeneralPage(model: model)
        case .appearance: AppearancePage(model: model)
        case .drawing: DrawingPage(model: model)
        case .sound: SoundPage(model: model)
        case .about: AboutPage(model: model)
        }
    }
}

private struct GeneralPage: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            if !AXIsProcessTrusted() {
                Card(title: "Permission") {
                    Row("Accessibility", detail: "Needed so clicks become taps and you can draw.") {
                        PillButton(title: "Open Settings") { NSWorkspace.shared.openAccessibilitySettings() }
                    }
                }
            }
            Card(title: "Shortcuts") {
                Row("Turn the pointer on or off") {
                    ShortcutField(shortcut: Preferences.toggleShortcut, model: model) { model.applyShortcut($0, for: .toggle) }
                }
                Row("Clear the drawing") {
                    ShortcutField(shortcut: Preferences.clearShortcut, model: model) { model.applyShortcut($0, for: .clear) }
                }
                Row("Turn the loupe on or off", detail: "Magnifies the screen under the fingertip. Turns the pointer on too.") {
                    ShortcutField(shortcut: Preferences.loupeShortcut, model: model) { model.applyShortcut($0, for: .loupe) }
                }
                Row("Open or close the whiteboard", detail: "White, black or glass, on the display the pointer is on.") {
                    ShortcutField(shortcut: Preferences.whiteboardShortcut, model: model) { model.applyShortcut($0, for: .whiteboard) }
                }
                Row("Hide or show the toolbar", detail: "For now, while the pointer is on. It's back the next time you turn the pointer on.") {
                    ShortcutField(shortcut: Preferences.toolbarShortcut, model: model) { model.applyShortcut($0, for: .toolbar) }
                }
            }
            if let error = model.shortcutError {
                Text(error).font(.system(size: 12)).foregroundColor(.red)
            }
            Card(title: "Clicks") {
                Row("When the pointer is on", detail: Preferences.pointerMode
                    ? "The hand is your cursor, over menus too, and clicks work as usual. It comes back after sleep, a lock or Settings, and Esc doesn't turn it off."
                    : "Clicks tap and dragging draws. Nothing underneath gets clicked.") {
                    MenuPicker(selection: model.binding({ Preferences.pointerMode }, { Preferences.pointerMode = $0 }),
                               choices: [("Tap and draw", false), ("Work as usual", true)])
                }
                Row(Preferences.pointerMode ? "Hold to tap and draw" : "Hold to use the app",
                    detail: Preferences.pointerMode ? "Clicks tap and dragging draws while you hold it." : "Clicks, drags and scrolls reach the app.") {
                    MenuPicker(selection: model.binding({ Preferences.interactKey }, { Preferences.interactKey = $0 }),
                               choices: InteractKey.allCases.map { ($0.title, $0) })
                }
                if Preferences.interactKey != .off && !Preferences.pointerMode {
                    Row("While holding", detail: Preferences.interactKeepsHand ? "The hand stays, in menus too." : "The normal cursor comes back, in menus too.") {
                        MenuPicker(selection: model.binding({ Preferences.interactKeepsHand }, { Preferences.interactKeepsHand = $0 }),
                                   choices: [("Show the cursor", false), ("Keep the hand", true)])
                    }
                }
                Row(Preferences.pointerMode ? "Double-tap ⇧ to switch to taps" : "Double-tap ⇧ to click through",
                    detail: Preferences.pointerMode
                        ? "Clicks tap until you double-tap again. The menu bar icon turns orange."
                        : "Clicks reach the app and the hand stays. Double-tap again for taps. The menu bar icon turns orange.") {
                    SettingSwitch(isOn: model.binding({ Preferences.doubleShiftClickThrough }, { Preferences.doubleShiftClickThrough = $0 }))
                }
                Row("During screenshots", detail: Preferences.handInScreenshots
                    ? "The crosshair and the hand both show, so the hand can be in the shot."
                    : "The hand steps aside for the crosshair. Works with ⌘⇧4, ⌘⇧5 and CleanShot's shortcuts.") {
                    MenuPicker(selection: model.binding({ Preferences.handInScreenshots }, { Preferences.handInScreenshots = $0 }),
                               choices: [("Hide the hand", false), ("Keep the hand", true)])
                }
                Row("Hide the hand while scrolling", detail: "It comes back as soon as the mouse moves.") {
                    SettingSwitch(isOn: model.binding({ Preferences.hideWhileScrolling }, { Preferences.hideWhileScrolling = $0 }))
                }
                if Preferences.pointerMode {
                    Row("Fade the hand when the mouse rests",
                        detail: "It comes back as soon as the mouse moves. While you present in tap mode, it stays.") {
                        SettingSwitch(isOn: model.binding({ Preferences.restFade }, { Preferences.restFade = $0 }))
                    }
                    if Preferences.restFade {
                        Row("Fade after") {
                            MenuPicker(selection: model.binding({ Preferences.restFadeSeconds }, { Preferences.restFadeSeconds = $0 }),
                                       choices: [("1 second", 1.0), ("2 seconds", 2.0), ("3 seconds", 3.0), ("5 seconds", 5.0), ("10 seconds", 10.0)])
                        }
                    }
                }
            }
            Card(title: "Menu bar") {
                Row("Show Pointy in the menu bar", detail: "When it's hidden, open Pointy again from Spotlight, Raycast or Finder to get to Settings.") {
                    SettingSwitch(isOn: model.binding({ Preferences.showMenuBarIcon }, { Preferences.showMenuBarIcon = $0 }))
                }
            }
            Card(title: "Startup") {
                Row("Open Pointy when you log in") {
                    SettingSwitch(isOn: model.binding({ Preferences.launchAtLogin }, { Preferences.launchAtLogin = $0 }))
                }
                Row("Turn the pointer on when Pointy opens") {
                    SettingSwitch(isOn: model.binding({ Preferences.turnOnAtLaunch }, { Preferences.turnOnAtLaunch = $0 }))
                }
                if let updater = model.updater {
                    Row("Check for updates automatically") {
                        SettingSwitch(isOn: model.binding({ updater.automaticallyChecks }, { updater.automaticallyChecks = $0 }))
                    }
                }
            }
        }
    }
}

private struct AppearancePage: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Card(title: "Toolbar") {
                Row("Show the toolbar", detail: Preferences.showToolbar
                    ? "Pops up when the pointer turns on and near the bottom of the screen. Pick a hand there."
                    : "Stays hidden. Press Esc to exit, or use the menu bar.") {
                    SettingSwitch(isOn: model.binding({ Preferences.showToolbar }, { Preferences.showToolbar = $0 }))
                }
                Row("Ink button", detail: "Change the colour while you present.") {
                    SettingSwitch(isOn: model.binding({ Preferences.showInkButton }, { Preferences.showInkButton = $0 }))
                }
            }
            pointer
            loupe
        }
    }

    private var loupe: some View {
        Card(title: "Loupe") {
            Row("Size") {
                Slider(value: model.binding({ Preferences.loupeSize }, { Preferences.loupeSize = $0 }), in: Preferences.loupeSizeRange)
                    .frame(width: 226)
                    .focusable(false)
            }
            Row("Magnification", detail: "While the loupe is on, hold ⌥ and scroll, or pick one from the toolbar's loupe button.") {
                HStack(spacing: 10) {
                    Slider(value: model.binding({ Preferences.loupeMagnification }, { Preferences.loupeMagnification = ($0 * 10).rounded() / 10 }),
                           in: Double(Loupe.magnificationRange.lowerBound)...Double(Loupe.magnificationRange.upperBound))
                        .frame(width: 180)
                        .focusable(false)
                    Text(String(format: "%.1f×", Preferences.loupeMagnification))
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundColor(.secondary)
                        .frame(width: 36, alignment: .trailing)
                }
            }
        }
    }

    private var pointer: some View {
        Card(title: "Pointer") {
            Row("Size") {
                HStack(spacing: 10) {
                    Image(systemName: "hand.point.up.left.fill").font(.system(size: 10)).foregroundColor(.secondary)
                    Slider(value: model.binding({ Double(Preferences.pointerSize) }, { Preferences.pointerSize = CGFloat($0) }),
                           in: Double(Preferences.pointerSizeRange.lowerBound)...Double(Preferences.pointerSizeRange.upperBound))
                        .frame(width: 180)
                        .focusable(false)
                    Image(systemName: "hand.point.up.left.fill").font(.system(size: 16)).foregroundColor(.secondary)
                }
            }
            Row("Shadow under the pointer") {
                SettingSwitch(isOn: model.binding({ Preferences.showShadow }, { Preferences.showShadow = $0 }))
            }
            Row("Swing to tap", detail: "How high the stick lifts before it swings down onto the spot.") {
                MenuPicker(selection: model.binding({ Preferences.swingHeight }, { Preferences.swingHeight = $0 }),
                           choices: Preferences.swingHeights.map { ($0.title, $0.height) })
            }
            Row("Ring where you tap", detail: "Shows each tap, so people can follow it in recordings.") {
                SettingSwitch(isOn: model.binding({ Preferences.tapRing }, { Preferences.tapRing = $0 }))
            }
            Row("Show shortcuts on screen", detail: "Shows shortcuts like ⌘C and clicks with ⌘, ⌥, ⌃ or ⇧ above the toolbar, so people can follow along. Never while you type a password.") {
                SettingSwitch(isOn: model.binding({ Preferences.showShortcuts }, { Preferences.showShortcuts = $0 }))
            }
        }
    }
}

private struct DrawingPage: View {
    @ObservedObject var model: SettingsModel
    private static let choices = Toolbar.fadeChoices.map { ($0.title, $0.seconds) }
    private static let penSizes = Toolbar.penSizes.map { ($0.title, $0.size) }
    private static let trailSpeeds: [(String, Double)] = [
        ("Slow", 800),
        ("Medium", 1400),
        ("Fast", 2000),
        ("Very fast", 3000),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            ink
            Card(title: "Screenshots") {
                Row("Save to", detail: "The toolbar's camera copies a screenshot with your drawing, or saves it here.") {
                    HStack(spacing: 10) {
                        Text(Preferences.screenshotFolder.lastPathComponent)
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                        PillButton(title: "Choose…") { chooseFolder() }
                    }
                }
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = Preferences.screenshotFolder
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        Preferences.screenshotFolder = url
        model.refresh()
    }

    private var ink: some View {
        Card(title: "Ink") {
            Row("Ink colour", detail: Preferences.inkChoice == .rainbow ? "Lines drift slowly through the colours as you draw." : "All pointers draw in \(Preferences.inkChoice.title.lowercased()).") {
                HStack(spacing: 8) {
                    ForEach(InkChoice.allCases, id: \.self) { choice in
                        InkSwatch(choice: choice, selected: Preferences.inkChoice == choice) {
                            Preferences.inkChoice = choice
                            model.refresh()
                        }
                    }
                }
            }
            Row("Pen size") {
                MenuPicker(selection: model.binding({ Preferences.penSize }, { Preferences.penSize = $0 }), choices: DrawingPage.penSizes)
            }
            Row("Lines fade", detail: "Clear them any time with \(Preferences.clearShortcut.display).") {
                MenuPicker(selection: model.binding({ Preferences.fadeSeconds }, { Preferences.fadeSeconds = $0 }), choices: DrawingPage.choices)
            }
            if Preferences.fade == .trail {
                Row("Erasing starts", detail: "Counted from when you let go.") {
                    HStack(spacing: 10) {
                        Slider(value: model.binding({ Preferences.trailDelay }, { Preferences.trailDelay = ($0 * 10).rounded() / 10 }),
                               in: Preferences.trailDelayRange)
                            .frame(width: 180)
                            .focusable(false)
                        Text(String(format: "%.1f s", Preferences.trailDelay))
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundColor(.secondary)
                            .frame(width: 36, alignment: .trailing)
                    }
                }
                Row("Erasing speed", detail: "Long lines take longer to erase than short ones.") {
                    MenuPicker(selection: model.binding({ Preferences.trailSpeed }, { Preferences.trailSpeed = $0 }),
                               choices: DrawingPage.trailSpeeds)
                }
            }
        }
    }
}

private struct SoundPage: View {
    @ObservedObject var model: SettingsModel
    private let columns = [GridItem(.adaptive(minimum: 104, maximum: 140), spacing: 8)]

    var body: some View {
        let on = Preferences.handSound
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Tap sound")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 4)
                LazyVGrid(columns: columns, spacing: 8) {
                    SoundTile(title: "Off", symbol: "speaker.slash.fill", selected: !on) {
                        Preferences.handSound = false
                        model.refresh()
                    }
                    ForEach(TapSoundChoice.allCases, id: \.self) { choice in
                        SoundTile(title: choice.title, symbol: "waveform", selected: on && Preferences.tapSound == choice) {
                            Preferences.tapSound = choice
                            Preferences.handSound = true
                            model.preview(choice)
                            model.refresh()
                        }
                    }
                }
                Text("Click a sound to hear it. It plays each time the hand taps.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 4)
            }
        }
        .onAppear { model.warmPreview() }
    }
}

private struct InkSwatch: View {
    let choice: InkChoice
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Group {
                if let color = choice.color {
                    Circle().fill(Color(cgColor: color))
                        .overlay(Circle().strokeBorder(Color.primary.opacity(choice == .black ? 0.35 : 0.15), lineWidth: 1))
                } else {
                    Circle().fill(AngularGradient(colors: [.red, .yellow, .green, .blue, .purple, .red], center: .center))
                }
            }
            .frame(width: 20, height: 20)
            .padding(3)
            .overlay(Circle().strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 2))
            .scaleEffect(hovering && !selected ? 1.08 : 1)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help(choice.title)
        .onHover { hovering = $0 }
    }
}

private struct SoundTile: View {
    let title: String
    let symbol: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundColor(selected ? .accentColor : .secondary)
                    .frame(height: 22)
                Text(title)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .foregroundColor(selected ? .primary : .secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(hovering ? 0.07 : 0.035))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor.opacity(0.7) : Color.clear, lineWidth: 1.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0 }
    }
}

private struct AboutPage: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 16) {
                if let icon = NSImage.appIcon {
                    Image(nsImage: icon).resizable().frame(width: 72, height: 72)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Pointy").font(.system(size: 18, weight: .bold))
                    Text("Version \(version)").font(.system(size: 12)).foregroundColor(.secondary)
                    Text("A pointing hand for your Mac. Free and open source.").font(.system(size: 12)).foregroundColor(.secondary)
                }
                Spacer()
                if let updater = model.updater {
                    PillButton(title: "Check for Updates") { updater.checkForUpdates() }
                }
            }
            Card(title: nil) {
                LinkRow(title: "Made by", detail: "Oktoeight", url: "https://github.com/oktoeight-com/oktoeight-pointy")
                LinkRow(title: "Report an issue", detail: "Bugs and ideas", url: "https://github.com/oktoeight-com/oktoeight-pointy/issues/new/choose")
                LinkRow(title: "License", detail: "MIT", url: "https://github.com/oktoeight-com/oktoeight-pointy/blob/main/LICENSE")
                LinkRow(title: "Acknowledgements", detail: "TinyHand, Sparkle", url: "https://github.com/oktoeight-com/oktoeight-pointy/blob/main/THIRD-PARTY-NOTICES.md")
            }
            HStack {
                Spacer()
                TextButton(title: "Reset all settings…") { model.resetAll() }
            }
        }
    }
}
