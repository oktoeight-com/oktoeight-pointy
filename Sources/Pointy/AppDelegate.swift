import AppKit
import ApplicationServices
import Carbon.HIToolbox

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let overlay = OverlayController()
    private let settings = SettingsWindow()
    private let updater = Updater()
    private let welcome = WelcomeWindow()
    private var permissionItem: NSMenuItem?
    private let menu = NSMenu()
    private var toggleItem: NSMenuItem?
    private var clearItem: NSMenuItem?
    private var soundItem: NSMenuItem?
    private var toolbarItem: NSMenuItem?
    private var toggleHotKey: UInt32?
    private var clearHotKey: UInt32?
    private lazy var automation = Automation(overlay: overlay) { [weak self] in
        self?.openSettings()
    }
    private var launched = false
    private var resumeAfterSettings = false
    private var pendingURLs: [URL] = []

    func application(_ application: NSApplication, open urls: [URL]) {
        guard launched else {
            pendingURLs += urls
            return
        }
        urls.forEach(automation.handle)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = editingMenu()
        HandAsset.preloadThumbnails(PointerStyle.allCases.compactMap(\.assetName))
        Log.write("launch \(Bundle.main.bundlePath) trusted=\(AXIsProcessTrusted())")
        CursorHider.enableBackgroundHiding()
        overlay.onActiveChanged = { [weak self] in
            self?.updateIcon()
            self?.automation.writeState()
        }
        overlay.onSoundChanged = { [weak self] in
            self?.refreshMenu()
            self?.automation.writeState()
        }
        overlay.extraPassThrough = { [weak self] in
            guard self?.statusItem.isVisible == true, let frame = self?.statusItem.button?.window?.frame else {
                return []
            }
            return [frame]
        }
        enableLaunchAtLoginOnFirstRun()
        updater.start()
        setupStatusItem()
        setupSettings()
        registerHotKeys()

        overlay.onNeedsPermission = { [weak self] in
            self?.welcome.show()
        }
        welcome.onTryIt = { [weak self] in
            self?.overlay.activate()
        }
        if !UserDefaults.standard.bool(forKey: WelcomeWindow.shownKey) || !AXIsProcessTrusted() {
            welcome.show()
        } else if Preferences.turnOnAtLaunch {
            overlay.activate()
        }

        automation.writeState()
        launched = true
        pendingURLs.forEach(automation.handle)
        pendingURLs = []
    }

    // Opening Pointy while it is running shows Settings, which is the way back when the menu bar icon is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        overlay.deactivate()
        try? FileManager.default.removeItem(at: Automation.stateURL)
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        updateIcon()
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusClicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])

        let permission = NSMenuItem(title: "Allow Accessibility…", action: #selector(showWelcome), keyEquivalent: "")
        permissionItem = permission
        menu.addItem(permission)
        let toggle = NSMenuItem(title: "", action: #selector(toggle), keyEquivalent: "")
        let clear = NSMenuItem(title: "", action: #selector(clearInk), keyEquivalent: "")
        let sound = NSMenuItem(title: "Tap Sound", action: #selector(toggleSound), keyEquivalent: "")
        let toolbar = NSMenuItem(title: "Show Toolbar", action: #selector(toggleToolbar), keyEquivalent: "")
        toggleItem = toggle
        clearItem = clear
        soundItem = sound
        toolbarItem = toolbar
        menu.addItem(toggle)
        menu.addItem(clear)
        menu.addItem(sound)
        menu.addItem(toolbar)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ","))
        if Updater.isAvailable {
            menu.addItem(NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: ""))
        }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Pointy", action: #selector(quit), keyEquivalent: "q"))
        menu.items.forEach { $0.target = self }
        menu.delegate = self

        statusItem.isVisible = Preferences.showMenuBarIcon
        NotificationCenter.default.addObserver(forName: Preferences.changed, object: nil, queue: .main) { [weak self] _ in
            guard let item = self?.statusItem, item.isVisible != Preferences.showMenuBarIcon else {
                return
            }
            item.isVisible = Preferences.showMenuBarIcon
        }
        observeMenuBarChanges()
    }

    // The status button keeps the layout of the menu bar it was drawn on. Moving to a display with a different
    // menu bar height or scale (a notched laptop to an external screen) clips the symbol until the image is set
    // again, so set it again whenever the button's screen or the display setup changes.
    private func observeMenuBarChanges() {
        let center = NotificationCenter.default
        let refresh: (Notification) -> Void = { [weak self] note in
            guard let self = self else {
                return
            }
            if let window = note.object as? NSWindow, window !== self.statusItem.button?.window {
                return
            }
            DispatchQueue.main.async { self.updateIcon() }
        }
        center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main, using: refresh)
        center.addObserver(forName: NSWindow.didChangeScreenNotification, object: nil, queue: .main, using: refresh)
        center.addObserver(forName: NSWindow.didChangeBackingPropertiesNotification, object: nil, queue: .main, using: refresh)
    }

    private func setupSettings() {
        settings.model.registerShortcut = { [weak self] s, isToggle in
            self?.apply(s, isToggle: isToggle) ?? false
        }
        settings.model.updater = Updater.isAvailable ? updater : nil
        settings.onClose = { [weak self] in
            guard let self = self, self.resumeAfterSettings else {
                return
            }
            self.resumeAfterSettings = false
            self.overlay.activate()
        }
        settings.model.onRecording = { [weak self] recording in
            if recording {
                self?.unregisterHotKeys()
            } else {
                self?.registerHotKeys()
            }
        }
    }

    @objc private func statusClicked() {
        let event = NSApp.currentEvent
        let wantsMenu = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        guard wantsMenu else {
            overlay.toggle()
            return
        }
        refreshMenu()
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    func menuWillOpen(_ menu: NSMenu) {
        overlay.suspendInput(true)
    }

    func menuDidClose(_ menu: NSMenu) {
        overlay.suspendInput(false)
    }

    private func refreshMenu() {
        let on = overlay.isActive
        toggleItem?.title = "\(on ? "Turn Pointer Off" : "Turn Pointer On")    \(Preferences.toggleShortcut.display)"
        clearItem?.title = "Clear Drawing    \(Preferences.clearShortcut.display)"
        soundItem?.state = overlay.soundOn ? .on : .off
        toolbarItem?.state = Preferences.showToolbar ? .on : .off
        permissionItem?.isHidden = AXIsProcessTrusted()
    }

    /// Saves a shortcut and registers both, or puts the old one back if the new keys can't be registered.
    private func apply(_ s: Shortcut, isToggle: Bool) -> Bool {
        let old = isToggle ? Preferences.toggleShortcut : Preferences.clearShortcut
        let save: (Shortcut) -> Void = isToggle ? { Preferences.toggleShortcut = $0 } : { Preferences.clearShortcut = $0 }
        unregisterHotKeys()
        save(s)
        if registerHotKeys() {
            return true
        }
        unregisterHotKeys()
        save(old)
        registerHotKeys()
        return false
    }

    @discardableResult
    private func registerHotKeys() -> Bool {
        guard toggleHotKey == nil, clearHotKey == nil else {
            return true
        }
        let t = Preferences.toggleShortcut
        let c = Preferences.clearShortcut
        toggleHotKey = HotKeyCenter.shared.register(keyCode: t.keyCode, modifiers: t.modifiers) { [weak self] in
            self?.overlay.toggle()
        }
        clearHotKey = HotKeyCenter.shared.register(keyCode: c.keyCode, modifiers: c.modifiers) { [weak self] in
            self?.overlay.clearInk()
        }
        return toggleHotKey != nil && clearHotKey != nil
    }

    private func unregisterHotKeys() {
        if let id = toggleHotKey {
            HotKeyCenter.shared.unregister(id)
        }
        if let id = clearHotKey {
            HotKeyCenter.shared.unregister(id)
        }
        toggleHotKey = nil
        clearHotKey = nil
    }

    @objc private func toggle() {
        overlay.toggle()
    }

    @objc private func clearInk() {
        overlay.clearInk()
    }

    @objc private func toggleSound() {
        overlay.soundOn.toggle()
    }

    @objc private func toggleToolbar() {
        Preferences.showToolbar.toggle()
    }

    @objc func openSettings() {
        // In pointer mode the hand is the everyday cursor, so it comes back when Settings closes.
        resumeAfterSettings = resumeAfterSettings || (overlay.isActive && Preferences.pointerMode)
        overlay.exit()
        settings.show()
    }

    @objc private func showWelcome() {
        overlay.exit()
        welcome.show()
    }

    @objc private func checkForUpdates() {
        overlay.exit()
        updater.checkForUpdates()
    }

    @objc private func quit() {
        overlay.deactivate()
        NSApp.terminate(nil)
    }

    private func enableLaunchAtLoginOnFirstRun() {
        let key = "loginItemSetUp"
        let path = Bundle.main.bundlePath
        let installed = path.hasPrefix("/Applications/") || path.hasPrefix(NSHomeDirectory() + "/Applications/")
        guard installed, !UserDefaults.standard.bool(forKey: key) else {
            return
        }
        UserDefaults.standard.set(true, forKey: key)
        Preferences.launchAtLogin = true
        Log.write("first run: open at login = \(Preferences.launchAtLogin)")
    }

    private func updateIcon() {
        let on = overlay.isActive
        let image = NSImage(systemSymbolName: on ? "hand.point.up.left.fill" : "hand.point.up.left",
                            accessibilityDescription: "Pointy")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 15, weight: .regular))
        image?.isTemplate = true
        statusItem.button?.image = image
        if overlay.isLatched, let image = image {
            statusItem.button?.image = AppDelegate.tinted(image, .systemOrange)
            statusItem.button?.toolTip = overlay.isClickThrough
                ? "Pointy clicks go through — double-tap ⇧ to tap again, click to turn off"
                : "Pointy taps — double-tap ⇧ for normal clicks, click to turn off"
            return
        }
        statusItem.button?.toolTip = overlay.isActive
            ? "Pointy is on — click to turn off, right-click for the menu"
            : "Pointy — click to turn on, right-click for the menu"
    }

    // Status bar buttons ignore contentTintColor on template images, so bake the colour in.
    private static func tinted(_ image: NSImage, _ color: NSColor) -> NSImage {
        let tinted = NSImage(size: image.size, flipped: false) { rect in
            image.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        tinted.isTemplate = false
        return tinted
    }

    private func editingMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(withTitle: "Quit Pointy", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        return main
    }
}
