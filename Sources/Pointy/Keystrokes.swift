import AppKit
import Carbon.HIToolbox

/// A shortcut or modifier-click the event tap saw, for showing on screen while presenting.
enum Keystroke {
    case key(code: Int64, flags: CGEventFlags, isRepeat: Bool)
    case click(right: Bool, flags: CGEventFlags)

    private static let modifierMask: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand]

    /// Keys that aren't typing, by key code, with the name to show. Space is not here: it is typing
    /// unless ⌘ or ⌃ is held, like a letter.
    private static let specialKeys: [Int64: String] = [
        Int64(kVK_Escape): "Esc", Int64(kVK_Return): "↩", Int64(kVK_ANSI_KeypadEnter): "Enter",
        Int64(kVK_Tab): "⇥", Int64(kVK_Delete): "⌫", Int64(kVK_ForwardDelete): "⌦",
        Int64(kVK_LeftArrow): "←", Int64(kVK_RightArrow): "→", Int64(kVK_UpArrow): "↑", Int64(kVK_DownArrow): "↓",
        Int64(kVK_PageUp): "Page Up", Int64(kVK_PageDown): "Page Down", Int64(kVK_Home): "Home", Int64(kVK_End): "End",
        Int64(kVK_F1): "F1", Int64(kVK_F2): "F2", Int64(kVK_F3): "F3", Int64(kVK_F4): "F4", Int64(kVK_F5): "F5",
        Int64(kVK_F6): "F6", Int64(kVK_F7): "F7", Int64(kVK_F8): "F8", Int64(kVK_F9): "F9", Int64(kVK_F10): "F10",
        Int64(kVK_F11): "F11", Int64(kVK_F12): "F12", Int64(kVK_F13): "F13", Int64(kVK_F14): "F14", Int64(kVK_F15): "F15",
        Int64(kVK_F16): "F16", Int64(kVK_F17): "F17", Int64(kVK_F18): "F18", Int64(kVK_F19): "F19", Int64(kVK_F20): "F20",
    ]

    /// Whether a key press is a shortcut rather than typing. Safe on the tap's thread, so ordinary typing
    /// never leaves it. ⌥ and ⇧⌥ on their own type characters (on a Norwegian layout ⌥2 is @), so only
    /// ⌘ or ⌃ makes a character key a shortcut; special keys show alone or with any modifier.
    static func worthShowing(code: Int64, flags: CGEventFlags) -> Bool {
        specialKeys[code] != nil || !flags.intersection([.maskCommand, .maskControl]).isEmpty
    }

    /// Whether a click carries a modifier worth showing. A plain click already shows as a tap.
    static func worthShowing(clickFlags flags: CGEventFlags) -> Bool {
        !flags.intersection(modifierMask).isEmpty
    }

    /// The modifiers in the Mac's order: ⌃⌥⇧⌘.
    static func symbols(_ flags: CGEventFlags) -> String {
        var s = ""
        if flags.contains(.maskControl) { s += "⌃" }
        if flags.contains(.maskAlternate) { s += "⌥" }
        if flags.contains(.maskShift) { s += "⇧" }
        if flags.contains(.maskCommand) { s += "⌘" }
        return s
    }

    /// What to show, like ⇧⌘Z, ⌘ Space or ⌃ Click, or nil for typing and keys without a name.
    /// Reads the keyboard layout, so call it on the main thread.
    var label: String? {
        switch self {
        case let .key(code, flags, _):
            guard Keystroke.worthShowing(code: code, flags: flags),
                  let name = Keystroke.specialKeys[code] ?? Keystroke.character(for: code) else {
                return nil
            }
            let mods = Keystroke.symbols(flags)
            // Word names read better apart from the symbols: ⌘ Space, ⌥ Page Up. F-keys stay together.
            let spaced = !mods.isEmpty && name.count > 1 && !name.hasPrefix("F")
            return mods + (spaced ? " " : "") + name
        case let .click(right, flags):
            guard Keystroke.worthShowing(clickFlags: flags) else {
                return nil
            }
            return Keystroke.symbols(flags) + (right ? " Right Click" : " Click")
        }
    }

    /// The key's character on the current layout with no modifiers, upper-cased, so ⌘ on the key
    /// left of 0 on a Norwegian keyboard shows ⌘+ rather than the US layout's ⌘-.
    private static func character(for code: Int64) -> String? {
        if code == Int64(kVK_Space) {
            return "Space"
        }
        let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue()
        var data = source.flatMap { TISGetInputSourceProperty($0, kTISPropertyUnicodeKeyLayoutData) }
        if data == nil {
            // Some input methods have no layout data of their own; their ASCII-capable layout does.
            let ascii = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue()
            data = ascii.flatMap { TISGetInputSourceProperty($0, kTISPropertyUnicodeKeyLayoutData) }
        }
        guard let data = data else {
            return nil
        }
        let layoutData = Unmanaged<CFData>.fromOpaque(data).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(layoutData) else {
            return nil
        }
        var deadKeys: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var length = 0
        let status = bytes.withMemoryRebound(to: UCKeyboardLayout.self, capacity: 1) { layout in
            UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()),
                           OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, chars.count, &length, &chars)
        }
        guard status == noErr, length > 0 else {
            return nil
        }
        let s = String(utf16CodeUnits: chars, count: length).trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        return s.isEmpty ? nil : s.uppercased()
    }
}

/// Shows the shortcuts the presenter presses in a dark glass pill above the toolbar, so people watching
/// can follow along. The last few stay side by side, the newest brightest, and the pill fades soon after.
final class KeystrokeDisplay {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private struct Entry {
        let label: String
        var count: Int
    }

    private static let maxEntries = 3
    private static let showSeconds: TimeInterval = 1.5

    private let panel: Panel
    private let row = NSStackView()
    private var entries: [Entry] = []
    private var hideWork: DispatchWorkItem?
    /// Bumped on each show, so a fade-out that finishes after a newer shortcut leaves the pill up.
    private var generation = 0

    init() {
        panel = Panel(contentRect: CGRect(x: 0, y: 0, width: 120, height: 76),
                      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        // The toolbar's level: above apps and full-screen windows, below the hand.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.alphaValue = 0
        let background = NSVisualEffectView.darkGlass(radius: 20)
        panel.contentView = background
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        row.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        background.addFilling(row)
    }

    /// Shows `stroke` on `screen`, above `toolbar` (the toolbar's frame) with room for its hint row.
    /// Does nothing when the setting is off, for typing, or while a password field has secure input.
    func show(_ stroke: Keystroke, on screen: NSScreen, above toolbar: CGRect) {
        guard Preferences.showShortcuts, !IsSecureEventInputEnabled(), let label = stroke.label else {
            return
        }
        let visible = hideWork != nil
        if visible, let last = entries.last, last.label == label {
            // A held key repeats: keep the pill up without counting each repeat.
            if case .key(_, _, true) = stroke {} else {
                entries[entries.count - 1].count += 1
            }
        } else {
            entries = (visible ? entries : []) + [Entry(label: label, count: 1)]
            entries = Array(entries.suffix(KeystrokeDisplay.maxEntries))
        }
        rebuild()
        place(on: screen, above: toolbar)

        generation += 1
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            panel.animator().alphaValue = 1
        }
        hideWork?.cancel()
        let hide = DispatchWorkItem { [weak self] in
            self?.hide(animated: true)
        }
        hideWork = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + KeystrokeDisplay.showSeconds, execute: hide)
    }

    func hide(animated: Bool) {
        hideWork?.cancel()
        hideWork = nil
        let shown = generation
        guard animated else {
            panel.alphaValue = 0
            panel.orderOut(nil)
            entries = []
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.35
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self = self, self.generation == shown else {
                return
            }
            self.panel.orderOut(nil)
            self.entries = []
        })
    }

    private func rebuild() {
        row.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (i, entry) in entries.enumerated() {
            let newest = i == entries.count - 1
            row.addArrangedSubview(KeystrokeDisplay.keycap(entry, alpha: newest ? 1 : 0.45))
        }
        row.layoutSubtreeIfNeeded()
        panel.setContentSize(row.fittingSize)
    }

    /// Centred on the screen, above the toolbar and the space its hint row takes (12 + 36 points), so the
    /// two never overlap.
    private func place(on screen: NSScreen, above toolbar: CGRect) {
        let size = panel.frame.size
        let barTop = screen.frame.intersects(toolbar) ? toolbar.maxY : screen.visibleFrame.minY + 70
        let x = min(max(screen.frame.midX - size.width / 2, screen.visibleFrame.minX + 8), screen.visibleFrame.maxX - size.width - 8)
        panel.setFrameOrigin(CGPoint(x: x, y: barTop + 60))
    }

    /// One shortcut in a lighter rounded key, in type big enough to read on a shared screen.
    private static func keycap(_ entry: Entry, alpha: CGFloat) -> NSView {
        let text = NSMutableAttributedString(string: entry.label, attributes: [
            .font: NSFont.systemFont(ofSize: 34, weight: .semibold),
            .foregroundColor: NSColor(white: 1, alpha: alpha),
        ])
        if entry.count > 1 {
            text.append(NSAttributedString(string: "  ×\(entry.count)", attributes: [
                .font: NSFont.systemFont(ofSize: 22, weight: .semibold),
                .foregroundColor: NSColor(white: 1, alpha: alpha * 0.6),
            ]))
        }
        let label = NSTextField(labelWithAttributedString: text)
        let cap = NSView()
        cap.wantsLayer = true
        cap.layer?.backgroundColor = NSColor(white: 1, alpha: 0.1 * alpha).cgColor
        cap.layer?.cornerRadius = 12
        cap.layer?.borderWidth = 1
        cap.layer?.borderColor = NSColor(white: 1, alpha: 0.14 * alpha).cgColor
        label.translatesAutoresizingMaskIntoConstraints = false
        cap.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cap.leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: cap.trailingAnchor, constant: -16),
            label.topAnchor.constraint(equalTo: cap.topAnchor, constant: 6),
            label.bottomAnchor.constraint(equalTo: cap.bottomAnchor, constant: -6),
        ])
        return cap
    }

    /// Renders the pill showing `strokes` on a dark backdrop, for --keystroke-test.
    func snapshot(_ strokes: [Keystroke]) -> NSBitmapImageRep? {
        entries = []
        for stroke in strokes {
            guard let label = stroke.label else {
                continue
            }
            if let last = entries.last, last.label == label {
                entries[entries.count - 1].count += 1
            } else {
                entries = Array((entries + [Entry(label: label, count: 1)]).suffix(KeystrokeDisplay.maxEntries))
            }
        }
        rebuild()
        guard let view = panel.contentView else {
            return nil
        }
        view.layer?.backgroundColor = NSColor(white: 0.16, alpha: 1).cgColor
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            return nil
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        view.layer?.backgroundColor = nil
        return rep
    }
}
