import AppKit
import Carbon.HIToolbox

final class OverlayController {
    private final class OverlayWindow: NSWindow {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private let window: OverlayWindow
    // Not private, for E2ETest.
    let armView: ArmView
    let inputTap = InputTap()
    private let tapSound = TapSound()
    private var resumeAfterSystem = false
    private var guardCursorUntil = Date.distantPast
    private var timer: Timer?
    private var currentFrame: CGRect?
    /// Each display's drawings and whiteboard, made when the pointer first visits it while Pointy is on.
    private var boards: [CGDirectDisplayID: Board] = [:]
    private var currentDisplay: CGDirectDisplayID?
    private var downPoint: CGPoint?
    private var buttonSeenDown = false
    private var dragEvents = 0
    /// A press plays its sound on release, and only if it stayed a tap rather than a stroke.
    private var tapPending = false

    private let toolbar = Toolbar()
    private let keystrokes = KeystrokeDisplay()
    private let textEditor = TextEditor()
    /// The placed text being edited again; hidden until the edit is placed or cancelled.
    private var editingText: CATextLayer?
    private var revealUntil = Date.distantPast
    /// Set by the toolbar's hide button and its shortcut for as long as the pointer stays on, over the setting.
    private var toolbarShownForNow: Bool?
    private var normalCursor = false
    private var ownMenuOpen = false
    private var menuRects: [CGRect] = []
    private var coverRects: [CGRect] = []
    private var lastMenuScan = Date.distantPast
    private var menuOpeningUntil = Date.distantPast
    private var escHotKey: UInt32?
    private var lastPermissionCheck = Date.distantPast

    private static let busyInterval: TimeInterval = 1.0 / 120.0
    private static let idleInterval: TimeInterval = 1.0 / 20.0
    private static let idleAfter: TimeInterval = 0.5
    /// After this long without the mouse moving, stop the timer altogether. The idle monitors
    /// wake it the moment the mouse moves, a button is pressed or a modifier changes.
    private static let sleepAfter: TimeInterval = 3
    private static let menuScanFast: TimeInterval = 0.05
    private static let menuScanSlow: TimeInterval = 0.25
    private var timerInterval: TimeInterval = 0
    private var idleMonitors: [Any] = []
    private var lastMouse: CGPoint?
    private var stillSince = Date()
    private var lastButtonEvent = Date.distantPast

    private(set) var isActive = false
    private var activity: NSObjectProtocol?
    private var shiftMonitors: [Any] = []
    private var shiftDownAt: Date?
    private var shiftDownInputs: UInt32 = 0
    private var lastShiftTap = Date.distantPast
    private var lastShiftTapInputs: UInt32 = 0

    private static let shiftTapMax: TimeInterval = 0.3
    private static let shiftDoubleMax: TimeInterval = 0.35
    var onActiveChanged: (() -> Void)?
    var onNeedsPermission: (() -> Void)?

    init() {
        let frame = (NSScreen.main ?? NSScreen.screens.first).map { $0.frame }
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        window = OverlayWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]

        armView = ArmView(frame: NSRect(origin: .zero, size: frame.size))
        window.contentView = armView

        inputTap.onMouseDown = { [weak self] in
            guard let self = self else {
                return
            }
            self.toolbar.closeTray(unlessAt: NSEvent.mouseLocation)
            self.armView.buttonDown()
            self.armView.held = true
            self.tapPending = true
            self.toolbar.hideHint()
            self.downPoint = self.localMouse()
            self.dragEvents = 0
            Log.write("press at \(self.downPoint.map { "\(Int($0.x)),\(Int($0.y))" } ?? "?")")
            self.noteButtonEvent()
        }
        inputTap.onLeftDragged = { [weak self] in
            self?.dragEvents += 1
            self?.drag()
            self?.wake()
        }
        inputTap.onMouseUp = { [weak self] in
            self?.release()
            self?.noteButtonEvent()
        }
        inputTap.onInteractDown = { [weak self] in
            self?.toolbar.closeTray(unlessAt: NSEvent.mouseLocation)
            self?.armView.press()
            self?.armView.held = true
            self?.noteButtonEvent()
        }
        inputTap.onInteractUp = { [weak self] in
            self?.armView.held = false
            self?.guardCursorUntil = Date().addingTimeInterval(2)
            CursorHider.reassert(urgent: true)
            self?.noteButtonEvent()
        }
        inputTap.onPassThroughPress = { [weak self] location in
            self?.toolbar.closeTray(unlessAt: NSEvent.mouseLocation)
            guard let screen = self?.currentScreen() else {
                return
            }
            let bar = OverlayController.cgRect(OverlayController.menuBarRect(screen))
            if bar.contains(location) {
                self?.menuOpeningUntil = Date().addingTimeInterval(1)
            }
            self?.noteButtonEvent()
        }
        // Reading down a page, the hand would sit over the text; it fades until the mouse moves again.
        inputTap.onScroll = { [weak self] in
            guard let self = self, self.isActive, Preferences.hideWhileScrolling, self.downPoint == nil,
                  !self.armView.ink.isDrawing, !self.normalCursor else {
                return
            }
            self.armView.setResting(true)
        }
        inputTap.onKeystroke = { [weak self] stroke in
            guard let self = self, let screen = self.currentScreen() else {
                return
            }
            self.keystrokes.show(stroke, on: screen, above: self.toolbar.frame)
        }
        inputTap.onCapture = { [weak self] on in
            Log.write(on ? "screenshot shortcut: real cursor for the capture" : "screenshot capture ended")
            if on {
                self?.keystrokes.hide(animated: false)
            }
            self?.wake()
        }
        inputTap.onScreenLocked = { [weak self] in
            self?.turnOffForSystem("click on locked screen")
        }
        observeLockAndSleep()

        toolbar.onPick = { [weak self] style in
            self?.pick(style)
        }
        toolbar.onTool = { [weak self] tool in
            guard let self = self else {
                return
            }
            // A text field left open would stay on screen over the new tool, so place it first.
            self.textEditor.commit()
            self.armView.ink.tool = tool
            self.toolbar.select(tool)
            // Picking a drawing tool means drawing, so clicks stop going through to apps.
            if self.inputTap.clickThrough {
                self.setClickThrough(false)
            }
        }
        textEditor.onCommit = { [weak self] text, rect in
            guard let self = self, let frame = self.currentFrame else {
                return
            }
            let replacing = self.editingText
            if let old = replacing {
                self.editingText = nil
                self.armView.ink.finishEditing(old, placed: true)
            }
            guard text.length > 0 else {
                return
            }
            defer {
                // Taking out the old text and placing the new one undo as one step.
                if replacing != nil {
                    self.armView.ink.joinLastSteps()
                }
            }
            // The field draws its text 2 points in from its left edge. With the text tool still in hand,
            // the new text shows its handle, so it can be moved or resized straight away.
            let placed = self.armView.ink.addText(text, in: CGRect(x: rect.minX - frame.minX + 2, y: rect.minY - frame.minY,
                                                                   width: rect.width, height: rect.height))
            if self.armView.ink.tool == .text {
                self.armView.ink.select(placed)
            }
        }
        textEditor.onCancel = { [weak self] in
            guard let self = self, let old = self.editingText else {
                return
            }
            self.editingText = nil
            self.armView.ink.finishEditing(old, placed: false)
        }
        textEditor.onEnd = { [weak self] in
            self?.wake()
        }
        toolbar.onToggleClicks = { [weak self] in
            guard let self = self else {
                return
            }
            self.setClickThrough(!self.inputTap.clickThrough)
        }
        toolbar.onClear = { [weak self] in
            self?.clearInk()
        }
        toolbar.onUndo = { [weak self] in
            self?.armView.ink.undo()
        }
        toolbar.onRedo = { [weak self] in
            self?.armView.ink.redo()
        }
        adopt(armView.ink)
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            self?.refreshBoards()
        }
        inputTap.onUndoKey = { [weak self] redo in
            if redo {
                self?.armView.ink.redo()
            } else {
                self?.armView.ink.undo()
            }
        }
        toolbar.onSpotlight = { [weak self] in
            guard let self = self else {
                return
            }
            self.armView.spotlightOn.toggle()
            self.toolbar.setSpotlight(self.armView.spotlightOn)
            self.wake()
        }
        toolbar.onWhiteboard = { [weak self] style in
            self?.setWhiteboard(style)
        }
        toolbar.onLoupe = { [weak self] in
            self?.toggleLoupe()
        }
        armView.loupe.onFailure = { [weak self] in
            self?.loupeTurnedOff()
            self?.toolbar.showHint([("Loupe", "couldn't capture the screen. Check Screen Recording in System Settings")], for: 5)
        }
        inputTap.onLoupeScroll = { [weak self] delta in
            self?.armView.loupe.zoom(by: delta)
        }
        toolbar.onScreenshot = { [weak self] toFile in
            self?.takeScreenshot(toFile: toFile)
        }
        toolbar.onHide = { [weak self] in
            self?.setToolbarShown(false)
        }
        toolbar.onExit = { [weak self] in
            self?.exit()
        }
        toolbar.onFixPermission = { [weak self] in
            self?.exit()
            self?.onNeedsPermission?()
        }
        toolbar.select(armView.style)
        toolbar.select(armView.ink.tool)
        tapSound.enabled = soundOn
        NotificationCenter.default.addObserver(forName: Preferences.changed, object: nil, queue: .main) { [weak self] _ in
            self?.syncSound()
            self?.inputTap.interactKey = Preferences.interactKey.cgFlags
            if let self = self, !Preferences.doubleShiftClickThrough, self.isLatched {
                self.setClickThrough(Preferences.pointerMode)
            }
            self?.armView.updateInkColor()
            self?.tapSound.select(Preferences.tapSound)
            if let self = self, self.armView.style != PointerStyle.saved {
                self.pick(PointerStyle.saved)
            }
        }
    }

    var soundOn: Bool {
        get { Preferences.handSound }
        set { Preferences.handSound = newValue }
    }
    var onSoundChanged: (() -> Void)?

    func pick(_ style: PointerStyle) {
        armView.setStyle(style)
        PointerStyle.saved = armView.style
        toolbar.select(armView.style)
        syncSound()
    }

    private func syncSound() {
        tapSound.enabled = soundOn
        onSoundChanged?()
    }

    var extraPassThrough: (() -> [CGRect])?

    func suspendInput(_ suspended: Bool) {
        guard isActive, inputTap.isInstalled else {
            return
        }
        ownMenuOpen = suspended
        inputTap.setActive(!suspended)
        if let screen = currentScreen() {
            updateZones(mouse: NSEvent.mouseLocation, screen: screen)
        }
    }

    func exit() {
        clearInk()
        deactivate()
    }

    private func observeLockAndSleep() {
        let distributed = DistributedNotificationCenter.default()
        for name in ["com.apple.screenIsLocked", "com.apple.screensaver.didstart"] {
            distributed.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                self?.turnOffForSystem(name)
            }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        let names: [Notification.Name] = [
            NSWorkspace.screensDidSleepNotification,
            NSWorkspace.willSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification,
        ]
        for name in names {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.turnOffForSystem(name.rawValue)
            }
        }
        distributed.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            self?.resumeAfterSystemIfNeeded("unlocked")
        }
        let wakes: [Notification.Name] = [
            NSWorkspace.screensDidWakeNotification,
            NSWorkspace.didWakeNotification,
            NSWorkspace.sessionDidBecomeActiveNotification,
        ]
        for name in wakes {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    self?.resumeAfterSystemIfNeeded(name.rawValue)
                }
            }
        }
        workspace.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.followSpace()
        }
    }

    private func followSpace() {
        guard isActive else {
            return
        }
        // The window list changes with the Space, so scan for menus and covers again on the next tick.
        defer { lastMenuScan = .distantPast }
        // A whiteboard belongs to the Space it was opened on; it would otherwise cover the next one too.
        // Its drawing stays, and opening the whiteboard again shows it.
        closeWhiteboards()
        let onSpace = window.isOnActiveSpace
        Log.write("space changed, overlay on active space=\(onSpace)")
        if onSpace {
            return
        }
        window.orderFrontRegardless()
        toolbar.show()
        currentFrame = nil
        tick()
        Log.write("re-showed overlay, now on active space=\(window.isOnActiveSpace)")
    }

    var isClickThrough: Bool {
        isActive && inputTap.clickThrough
    }

    /// Double-tapping Shift has switched away from the mode the pointer starts in.
    var isLatched: Bool {
        isActive && inputTap.clickThrough != Preferences.pointerMode
    }

    private func installShiftMonitors() {
        guard shiftMonitors.isEmpty else {
            return
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] event in
            self?.shiftChanged(event.modifierFlags)
        }) {
            shiftMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] event in
            self?.shiftChanged(event.modifierFlags)
            return event
        }) {
            shiftMonitors.append(local)
        }
    }

    private func removeShiftMonitors() {
        shiftMonitors.forEach(NSEvent.removeMonitor)
        shiftMonitors = []
        shiftDownAt = nil
        lastShiftTap = .distantPast
    }

    // Keys and clicks pressed since boot. Comparing it across a Shift tap tells a clean tap
    // from typing a capital letter, without reading which keys were pressed.
    private static func inputCount() -> UInt32 {
        let types: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        return types.reduce(0) { $0 &+ CGEventSource.counterForEventType(.hidSystemState, eventType: $1) }
    }

    private func shiftChanged(_ flags: NSEvent.ModifierFlags) {
        if armView.ink.isDrawing {
            armView.ink.arrow = OverlayController.wantsArrow()
            armView.ink.even = OverlayController.wantsEven()
        }
        guard Preferences.doubleShiftClickThrough else {
            return
        }
        let held = flags.intersection([.shift, .control, .option, .command])
        if held == .shift {
            shiftDownAt = Date()
            shiftDownInputs = OverlayController.inputCount()
            return
        }
        guard held.isEmpty, let down = shiftDownAt else {
            shiftDownAt = nil
            lastShiftTap = .distantPast
            return
        }
        shiftDownAt = nil
        let inputs = OverlayController.inputCount()
        let now = Date()
        guard now.timeIntervalSince(down) < OverlayController.shiftTapMax, inputs == shiftDownInputs else {
            lastShiftTap = .distantPast
            return
        }
        let isDouble = down.timeIntervalSince(lastShiftTap) < OverlayController.shiftDoubleMax
            && shiftDownInputs == lastShiftTapInputs
        if isDouble {
            lastShiftTap = .distantPast
            setClickThrough(!inputTap.clickThrough)
            return
        }
        lastShiftTap = now
        lastShiftTapInputs = inputs
    }

    private func setClickThrough(_ on: Bool) {
        guard isActive else {
            return
        }
        inputTap.clickThrough = on
        toolbar.setLocked(!on)
        Log.write(on ? "click-through on" : "click-through off")
        if on {
            release()
        }
        toolbar.showHint(OverlayController.modeHint(clicksThrough: on), for: 1.5)
        wake()
        onActiveChanged?()
    }

    /// The hint for a mode. The first one after turning on spells out taps and drawing and how to exit.
    private static func modeHint(clicksThrough: Bool, firstRun: Bool = false) -> [(key: String, text: String)] {
        let key = Preferences.interactKey
        var parts: [(key: String, text: String)] = clicksThrough
            ? [("Clicks go through", "the hand stays")]
            : firstRun ? [("Click", "to tap"), ("Drag", "to draw")] : [("Taps", "clicks don't reach apps")]
        if key != .off {
            parts.append(clicksThrough ? ("Hold \(key.symbol)", "to tap and draw") : ("Hold \(key.symbol)", "to click for real"))
        }
        if Preferences.doubleShiftClickThrough {
            parts.append(clicksThrough ? ("Double-tap ⇧", "to tap") : ("Double-tap ⇧", "to click through"))
        }
        if firstRun && !clicksThrough {
            parts.append(("Esc", "to exit"))
        }
        return parts
    }

    private func turnOffForSystem(_ reason: String) {
        guard isActive else {
            return
        }
        Log.write("turning pointer off: \(reason)")
        deactivate()
        resumeAfterSystem = Preferences.pointerMode
    }

    // In pointer mode the hand is the everyday cursor, so it comes back after sleep or a lock.
    private func resumeAfterSystemIfNeeded(_ reason: String) {
        guard resumeAfterSystem, !isActive, !InputTap.screenLocked else {
            return
        }
        resumeAfterSystem = false
        Log.write("turning pointer back on: \(reason)")
        activate()
    }

    private func release() {
        if let start = downPoint {
            let moved = localMouse().map { Int(hypot($0.x - start.x, $0.y - start.y)) } ?? -1
            Log.write("release, drag events=\(dragEvents) moved=\(moved)pt stroke drawn=\(armView.ink.isDrawing)")
        }
        if tapPending && !armView.ink.isDrawing {
            let ink = armView.ink
            switch (ink.tool, downPoint) {
            case (.text, let start?):
                // On an existing text, edit it; elsewhere, start a new one.
                if let t = ink.text(at: start) {
                    editText(t)
                } else {
                    ink.select(nil)
                    openTextEditor(at: start)
                }
            case (.stamp, let start?):
                ink.stamp(at: start, width: armView.inkWidth)
                tapSound.play()
            default:
                let start = downPoint
                armView.swingTap()
                armView.afterLanding { [weak self] in
                    guard let self = self else {
                        return
                    }
                    self.tapSound.play()
                    if Preferences.tapRing, let start = start {
                        let color = ink.rainbow
                            ? NSColor(hue: CGFloat.random(in: 0..<1), saturation: 0.8, brightness: 0.95, alpha: 1).cgColor
                            : ink.color
                        self.armView.ripple(at: start, color: color)
                    }
                }
            }
        }
        resetPress()
        armView.ink.end()
    }

    /// Opens the text tool's field at a click, in the ink colour, or a random one for rainbow ink.
    private func openTextEditor(at local: CGPoint) {
        guard let frame = currentFrame else {
            return
        }
        let ink = armView.ink
        let color = ink.rainbow
            ? NSColor(hue: CGFloat.random(in: 0..<1), saturation: 0.85, brightness: 0.95, alpha: 1)
            : NSColor(cgColor: ink.color) ?? .white
        textEditor.begin(at: CGPoint(x: frame.minX + local.x, y: frame.minY + local.y),
                         font: Preferences.textFont.font(size: Preferences.textSize), color: color, level: window.level)
    }

    private func editText(_ t: CATextLayer) {
        guard let frame = currentFrame, let string = t.string as? NSAttributedString, string.length > 0 else {
            return
        }
        let attrs = string.attributes(at: 0, effectiveRange: nil)
        let font = attrs[.font] as? NSFont ?? Preferences.textFont.font(size: Preferences.textSize)
        let color = attrs[.foregroundColor] as? NSColor ?? .white
        textEditor.commit()
        editingText = t
        armView.ink.hideForEditing(t)
        textEditor.begin(at: CGPoint(x: frame.minX + t.frame.minX - 2, y: frame.minY + t.frame.midY),
                         font: font, color: color, level: window.level, text: string.string)
    }

    private func resetPress() {
        tapPending = false
        buttonSeenDown = false
        armView.held = false
        downPoint = nil
    }

    var style: PointerStyle { armView.style }

    var inkStrokes: Int { armView.ink.layer.sublayers?.count ?? 0 }

    var debugState: String {
        "held=\(armView.held) downPoint=\(downPoint != nil) drawing=\(armView.ink.isDrawing) strokes=\(inkStrokes)"
    }

    /// Erase all, from the toolbar, the shortcut or a link: on every display, since the drawing you want
    /// gone may be on the shared screen while the pointer is on another. Undo brings each one back.
    func clearInk() {
        let inks = boards.isEmpty ? [armView.ink] : boards.values.map(\.ink)
        inks.forEach { $0.eraseAll() }
    }

    /// Shows the toolbar's Undo and Redo for the ink being drawn on, whichever display or board it is.
    private func adopt(_ ink: Ink) {
        ink.onHistoryChange = { [weak self, weak ink] in
            guard let self = self, let ink = ink, ink === self.armView.ink else {
                return
            }
            self.toolbar.setHistory(canUndo: ink.canUndo, canRedo: ink.canRedo)
        }
    }

    /// Moves the pointer's drawing to `screen`: the display it left keeps its ink on its board, and this
    /// display's ink, kept on its board while the pointer was away, comes back to the overlay.
    private func switchBoard(to screen: NSScreen) {
        guard let id = Board.displayID(screen) else {
            return
        }
        if let old = currentDisplay.flatMap({ boards[$0] }), old.display != id {
            old.park(armView.ink)
        }
        let board = boards[id] ?? {
            let made = Board(screen: screen, display: id)
            adopt(made.screenInk)
            adopt(made.boardInk)
            boards[id] = made
            return made
        }()
        currentDisplay = id
        board.park(nil)
        armView.setInk(board.ink)
        toolbar.setWhiteboard(board.style)
        toolbar.setHistory(canUndo: board.ink.canUndo, canRedo: board.ink.canRedo)
        refreshBoards()
    }

    /// Shows the boards that hold something: a whiteboard, or a display's ink while the pointer is on
    /// another. Boards of displays that were unplugged go.
    private func refreshBoards() {
        let screens = Dictionary(NSScreen.screens.compactMap { s in Board.displayID(s).map { ($0, s) } },
                                 uniquingKeysWith: { a, _ in a })
        for (id, board) in boards {
            guard let screen = screens[id] else {
                board.reset()
                boards[id] = nil
                continue
            }
            if isActive && (board.style != nil || id != currentDisplay) {
                board.show(on: screen)
            } else {
                board.hide()
            }
        }
    }

    /// Opens the whiteboard in `style` on the pointer's display, or closes it with nil. The whiteboard
    /// has its own drawing; closing it brings the screen's drawing back.
    func setWhiteboard(_ style: WhiteboardStyle?) {
        guard isActive, let board = currentDisplay.flatMap({ boards[$0] }) else {
            return
        }
        textEditor.commit()
        if let style = style {
            Preferences.whiteboardStyle = style
            // Opening a board means drawing on it, so clicks stop going through to apps.
            if inputTap.clickThrough {
                setClickThrough(false)
            }
        }
        board.setStyle(style)
        armView.setInk(board.ink)
        toolbar.setWhiteboard(style)
        toolbar.setHistory(canUndo: board.ink.canUndo, canRedo: board.ink.canRedo)
        refreshBoards()
        wake()
    }

    /// Closes the whiteboard on every display.
    private func closeWhiteboards() {
        for board in boards.values where board.style != nil {
            if board.display == currentDisplay {
                setWhiteboard(nil)
            } else {
                // That display shows its screen drawing again, kept on its board while the pointer is away.
                board.setStyle(nil)
                board.park(board.ink)
            }
        }
        refreshBoards()
    }

    /// The whiteboard on the pointer's display, for the shortcut and links: opens the last style, or closes it.
    func toggleWhiteboard() {
        let open = currentDisplay.flatMap { boards[$0] }?.style != nil
        setWhiteboard(open ? nil : Preferences.whiteboardStyle)
    }

    var whiteboardStyle: WhiteboardStyle? { currentDisplay.flatMap { boards[$0] }?.style }

    /// Whether the toolbar pops up near the bottom of the screen: the setting, unless hidden or shown for now.
    var toolbarShown: Bool { toolbarShownForNow ?? Preferences.showToolbar }

    /// Hides or shows the toolbar until the pointer turns off, or for good when `saved` (the menu's Show Toolbar).
    func setToolbarShown(_ shown: Bool, saved: Bool = false) {
        toolbarShownForNow = saved ? nil : shown
        if saved {
            Preferences.showToolbar = shown
        }
        guard isActive else {
            return
        }
        revealUntil = shown ? Date().addingTimeInterval(3) : .distantPast
        tick()
        if shown {
            toolbar.hideHint()
        } else {
            toolbar.showHint([(Preferences.toolbarShortcut.display, "brings the toolbar back")], for: 2.5)
        }
    }

    /// For the shortcut: hides the toolbar while the pointer is on, or shows it again.
    func toggleToolbar() {
        if isActive {
            setToolbarShown(!toolbarShown)
        }
    }

    func toggleLoupe() {
        setLoupe(!(isActive && armView.loupe.isOn))
    }

    /// Turns the loupe on or off. Turning it on turns the pointer on too, and asks for Screen Recording
    /// the first time, since the loupe shows a live picture of the screen.
    func setLoupe(_ on: Bool) {
        guard on else {
            armView.loupe.setOn(false, screen: nil)
            loupeTurnedOff()
            return
        }
        if !isActive {
            activate()
        }
        guard isActive, let screen = currentScreen() else {
            return
        }
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            toolbar.showHint([("Screen Recording", "allow Pointy in System Settings, then turn the loupe on again")], for: 6)
            revealUntil = Date().addingTimeInterval(6)
            wake()
            return
        }
        armView.loupe.setOn(true, screen: screen)
        toolbar.setLoupe(armView.loupe.isOn)
        inputTap.loupeScroll = armView.loupe.isOn
        wake()
    }

    private func loupeTurnedOff() {
        toolbar.setLoupe(false)
        inputTap.loupeScroll = false
    }

    /// Set while a screenshot is taken, so the toolbar and the tool badge stay out of it.
    private var shooting = false

    /// Takes a screenshot of the screen the pointer is on, drawing and all, without the toolbar. It goes
    /// to the clipboard, or to the folder set in Settings.
    private func takeScreenshot(toFile: Bool) {
        guard let screen = currentScreen(), !shooting else {
            return
        }
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            toolbar.showHint([("Screen Recording", "allow Pointy in System Settings, then try again")], for: 5)
            return
        }
        shooting = true
        toolbar.setHiddenForScreenshot(true)
        armView.setToolBadge(nil)
        let hideHand = !Preferences.handInScreenshots
        if hideHand {
            armView.pointerHidden = true
        }
        let primary = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let f = screen.frame
        let region = "-R\(Int(f.minX)),\(Int(primary - f.maxY)),\(Int(f.width)),\(Int(f.height))"
        let shot = FileManager.default.temporaryDirectory.appendingPathComponent("Pointy-\(UUID().uuidString).png")
        let finish: (Bool) -> Void = { [weak self] ok in
            guard let self = self else {
                return
            }
            self.shooting = false
            self.toolbar.setHiddenForScreenshot(false)
            if hideHand {
                self.armView.pointerHidden = self.normalCursor
            }
            guard ok, FileManager.default.fileExists(atPath: shot.path) else {
                self.toolbar.showHint([("Screenshot failed", "see ~/Library/Logs/Pointy.log")], for: 3)
                return
            }
            self.deliverScreenshot(shot, toFile: toFile)
        }
        // A moment for the toolbar to fade out of the picture.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            p.arguments = ["-x", region, shot.path]
            p.terminationHandler = { process in
                DispatchQueue.main.async { finish(process.terminationStatus == 0) }
            }
            do {
                try p.run()
            } catch {
                Log.write("screenshot: \(error.localizedDescription)")
                finish(false)
            }
        }
    }

    private func deliverScreenshot(_ shot: URL, toFile: Bool) {
        defer { try? FileManager.default.removeItem(at: shot) }
        if !toFile {
            guard let image = NSImage(contentsOf: shot) else {
                return
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([image])
            toolbar.showHint([("Copied", "the screenshot is on the clipboard")], for: 2)
            return
        }
        let folder = Preferences.screenshotFolder
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        var target = folder.appendingPathComponent("Pointy \(stamp.string(from: Date())).png")
        var n = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = folder.appendingPathComponent("Pointy \(stamp.string(from: Date())) \(n).png")
            n += 1
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: shot, to: target)
            toolbar.showHint([("Saved", "to \(folder.lastPathComponent)")], for: 2)
        } catch {
            Log.write("screenshot save failed: \(error.localizedDescription)")
            toolbar.showHint([("Couldn't save", "pick another folder in Settings → Drawing")], for: 4)
        }
    }

    private func drag() {
        guard let start = downPoint, let p = localMouse() else {
            return
        }
        let ink = armView.ink
        if !ink.isDrawing {
            // The text tool drags only text it grabs; a drag elsewhere still opens a field on release.
            if hypot(p.x - start.x, p.y - start.y) < 4 || ink.tool == .stamp
                || (ink.tool == .text && !ink.grabsText(at: start)) {
                return
            }
            tapPending = false
            textEditor.commit()
            armView.press()
            ink.begin(at: start, width: armView.inkWidth)
        }
        ink.arrow = OverlayController.wantsArrow()
        ink.even = OverlayController.wantsEven()
        ink.extend(to: p)
        if ink.isHighlighting {
            findText(from: start, to: p)
        }
    }

    private let textQueue = DispatchQueue(label: "Pointy text lines", qos: .userInteractive)
    private var findingText = false
    private var nextTextSearch: (CGPoint, CGPoint)?

    /// Looks up the lines of text under a highlighter drag, one search at a time, and marks them. While
    /// a search runs, only the latest drag position waits for the next one.
    private func findText(from start: CGPoint, to end: CGPoint) {
        guard let frame = currentFrame, let primary = NSScreen.screens.first?.frame else {
            return
        }
        if findingText {
            nextTextSearch = (start, end)
            return
        }
        findingText = true
        // Accessibility measures from the top left of the main screen; the overlay from its own bottom left.
        let global = { (p: CGPoint) in CGPoint(x: frame.minX + p.x, y: primary.height - (frame.minY + p.y)) }
        let (a, b) = (global(start), global(end))
        let pid = getpid()
        textQueue.async { [weak self] in
            let lines = TextLines.lines(from: a, to: b, skipping: pid)
            DispatchQueue.main.async {
                guard let self = self else {
                    return
                }
                self.findingText = false
                if self.armView.ink.isHighlighting {
                    self.armView.ink.markText(lines?.map {
                        CGRect(x: $0.minX - frame.minX, y: primary.height - $0.maxY - frame.minY, width: $0.width, height: $0.height)
                    })
                }
                if let next = self.nextTextSearch {
                    self.nextTextSearch = nil
                    if self.armView.ink.isHighlighting {
                        self.findText(from: next.0, to: next.1)
                    }
                }
            }
        }
    }

    private static func wantsArrow() -> Bool {
        CGEventSource.flagsState(.hidSystemState).contains(.maskCommand)
    }

    /// ⇧ keeps a shape's sides equal: a square or a circle.
    private static func wantsEven() -> Bool {
        CGEventSource.flagsState(.hidSystemState).contains(.maskShift)
    }

    private func localMouse() -> CGPoint? {
        guard let frame = currentFrame else {
            return nil
        }
        let mouse = NSEvent.mouseLocation
        return CGPoint(x: mouse.x - frame.origin.x, y: mouse.y - frame.origin.y)
    }

    func toggle() {
        if isActive {
            deactivate()
            return
        }
        activate()
    }

    static let hintShownKey = "firstRunHintShown"

    @discardableResult
    func activate() -> Bool {
        guard !isActive else {
            return inputTap.isInstalled
        }
        guard AXIsProcessTrusted() else {
            Log.write("activate skipped: not trusted")
            onNeedsPermission?()
            return false
        }
        isActive = true
        resumeAfterSystem = false
        toolbarShownForNow = nil
        currentFrame = nil
        tapSound.warm()
        // Before the first tick, which reads them to decide whether Esc turns the pointer off.
        inputTap.interactKey = Preferences.interactKey.cgFlags
        inputTap.clickThrough = Preferences.pointerMode
        toolbar.setLocked(!Preferences.pointerMode)
        inputTap.captureKeys = InputTap.captureKeys()

        CursorHider.hide()
        window.rejoinAllSpaces()
        toolbar.rejoinAllSpaces()
        tick()
        window.orderFrontRegardless()
        // The scan in that tick ran before the overlay was listed, so scan again on the next one.
        lastMenuScan = .distantPast

        stillSince = Date()
        runTimer(every: OverlayController.busyInterval)

        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .latencyCritical], reason: "Pointy pointer is on")
        let installed = inputTap.install()
        installShiftMonitors()
        inputTap.setActive(installed)
        Log.write("activate trusted=\(AXIsProcessTrusted()) tapInstalled=\(installed)")

        if let screen = currentScreen() {
            toolbar.place(on: screen)
        }
        toolbar.setNeedsPermission(!installed)
        toolbar.show()
        revealUntil = Date().addingTimeInterval(3)
        if installed && !UserDefaults.standard.bool(forKey: OverlayController.hintShownKey) {
            UserDefaults.standard.set(true, forKey: OverlayController.hintShownKey)
            toolbar.showHint(OverlayController.modeHint(clicksThrough: Preferences.pointerMode, firstRun: true), for: 10)
            revealUntil = Date().addingTimeInterval(10)
        }
        onActiveChanged?()
        return installed
    }

    func deactivate() {
        guard isActive else {
            return
        }
        isActive = false
        textEditor.commit()
        restCheck?.cancel()
        restCheck = nil
        armView.setResting(false)

        timer?.invalidate()
        timer = nil
        timerInterval = 0
        removeIdleMonitors()
        removeShiftMonitors()
        inputTap.setActive(false)
        inputTap.clickThrough = false
        if let a = activity {
            ProcessInfo.processInfo.endActivity(a)
            activity = nil
        }
        resetPress()
        boards.values.forEach { $0.reset() }
        boards = [:]
        currentDisplay = nil
        armView.ink.clear()
        toolbar.setWhiteboard(nil)
        armView.spotlightOn = false
        toolbar.setSpotlight(false)
        setLoupe(false)
        inputTap.undoKeys = false
        window.ignoresMouseEvents = true
        window.orderOut(nil)
        toolbar.hide()
        keystrokes.hide(animated: false)
        normalCursor = false
        armView.pointerHidden = false
        inputTap.passThroughRects = []
        setEscEnabled(false)
        ownMenuOpen = false
        CursorHider.show()
        onActiveChanged?()
    }

    /// What updateZones found under the mouse, for tick().
    private struct Zones {
        /// Clicks tap and draw here rather than reaching the app underneath.
        let presenting: Bool
        /// The interact key is held or the mouse is over a menu, so the cursor needs hiding at once.
        let urgent: Bool
    }

    @discardableResult
    private func updateZones(mouse: CGPoint, screen: NSScreen) -> Zones {
        let menuBar = OverlayController.menuBarRect(screen)
        let drawing = armView.ink.isDrawing
        revealToolbar(mouse: mouse, drawing: drawing)
        scanMenus(mouse: mouse, menuBar: menuBar)

        let cgMouse = OverlayController.cgPoint(mouse)
        let overMenu = menuBar.contains(mouse) || menuRects.contains { $0.contains(cgMouse) }
            || Date() < menuOpeningUntil
        let key = inputTap.interactKey
        let keyHeld = !key.isEmpty && CGEventSource.flagsState(.hidSystemState).contains(key)
        let pressing = inputTap.interactPressing
        let interacting = keyHeld || pressing
        let through = inputTap.clickThrough
        let overCover = coverRects.contains { $0.contains(cgMouse) }
        // In pointer mode the hand is the cursor, so it stays over the menu bar and menus, right-click ones too.
        let keepHand = Preferences.interactKeepsHand || Preferences.pointerMode
        let normal = overCover || inputTap.capturing || (!drawing && !keepHand && ((interacting && !through) || overMenu || ownMenuOpen))
        // Esc cancels a screenshot rather than turning the pointer off.
        // While something covers the screen (loupe, spotlight, whiteboard), Esc ends it even when other keys
        // go to your apps, since there's no other quick way out.
        let covering = armView.loupe.isOn || armView.spotlightOn || whiteboardStyle != nil
        setEscEnabled(menuRects.isEmpty && !ownMenuOpen && (!through || covering) && !inputTap.capturing
                      && !textEditor.isEditing)

        if normal != normalCursor {
            let at = "at \(Int(mouse.x)),\(Int(mouse.y))"
            let why = inputTap.capturing ? "screenshot" : overCover ? "window in front" : interacting ? "interact key" : menuBar.contains(mouse) ? "menu bar" : "menu"
            Log.write(normal ? "real cursor (\(why)) \(at)" : "pointer back \(at)")
            normalCursor = normal
            armView.pointerHidden = normal && !(inputTap.capturing && Preferences.handInScreenshots)
            if normal {
                CursorHider.show()
            } else {
                CursorHider.hide()
            }
        }

        // The loupe stays while only the interact key brought the cursor back, so you can ⌥-scroll its
        // magnification and click what it magnifies. It steps aside over the toolbar, which it would cover.
        let overToolbar = toolbar.revealed && toolbar.frame.insetBy(dx: -12, dy: -12).contains(mouse)
        armView.loupe.suppressed = overToolbar || (armView.pointerHidden
            && !(interacting && !overMenu && !ownMenuOpen && !overCover && !inputTap.capturing))

        var rects = (extraPassThrough?() ?? []).map(OverlayController.cgRect)
        rects.append(OverlayController.cgRect(menuBar))
        rects.append(contentsOf: menuRects)
        if toolbar.revealed {
            rects.append(OverlayController.cgRect(toolbar.frame))
        }
        if let editor = textEditor.frame {
            rects.append(OverlayController.cgRect(editor))
        }
        inputTap.passThroughRects = rects
        return Zones(presenting: keyHeld == through && !pressing, urgent: interacting || overMenu)
    }

    private func revealToolbar(mouse: CGPoint, drawing: Bool) {
        let f = toolbar.frame
        let near = f.insetBy(dx: -80, dy: 0).union(f.offsetBy(dx: 0, dy: 90)).insetBy(dx: 0, dy: -10).contains(mouse)
        let needsPermission = !inputTap.isInstalled
        toolbar.setRevealed(needsPermission || (toolbarShown && !drawing && (near || Date() < revealUntil)))
    }

    /// Lists open menus and windows in front of the overlay, often while a menu is likely and rarely otherwise.
    private func scanMenus(mouse: CGPoint, menuBar: CGRect) {
        let menuLikely = !menuRects.isEmpty || ownMenuOpen || Date() < menuOpeningUntil
            || Date().timeIntervalSince(lastButtonEvent) < 2
            || menuBar.insetBy(dx: 0, dy: -40).contains(mouse)
            || CGEventSource.flagsState(.hidSystemState).isSuperset(of: [.maskCommand, .maskShift])   // ⌘⇧4, ⌘⇧5
        let scanEvery = menuLikely ? OverlayController.menuScanFast : OverlayController.menuScanSlow
        guard Date().timeIntervalSince(lastMenuScan) > scanEvery else {
            return
        }
        lastMenuScan = Date()
        let hadCover = !coverRects.isEmpty
        (menuRects, coverRects) = OverlayController.openMenus(overlay: window.windowNumber, overlayLevel: window.level.rawValue)
        if hadCover != !coverRects.isEmpty {
            Log.write(coverRects.isEmpty ? "no windows in front of the overlay" : "window in front of the overlay: \(coverRects.map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" })")
        }
    }

    /// Turns off the loupe, the spotlight and the whiteboard. False when none of them was on.
    private func closeCovers() -> Bool {
        var closed = false
        if armView.loupe.isOn {
            setLoupe(false)
            closed = true
        }
        if armView.spotlightOn {
            armView.spotlightOn = false
            toolbar.setSpotlight(false)
            closed = true
        }
        if whiteboardStyle != nil {
            setWhiteboard(nil)
            closed = true
        }
        if closed {
            wake()
        }
        return closed
    }

    private func setEscEnabled(_ enabled: Bool) {
        if enabled && isActive && escHotKey == nil {
            // Esc first closes what covers the screen (loupe, spotlight, whiteboard) and leaves the hand, the
            // drawing and the mode as they were; with none of those open it turns the pointer off.
            escHotKey = HotKeyCenter.shared.register(keyCode: UInt32(kVK_Escape), modifiers: 0) { [weak self] in
                guard let self = self else {
                    return
                }
                if !self.closeCovers() {
                    self.exit()
                }
            }
        }
        if !enabled, let id = escHotKey {
            HotKeyCenter.shared.unregister(id)
            escHotKey = nil
        }
    }

    private static func menuBarRect(_ screen: NSScreen) -> CGRect {
        let height = max(24, screen.frame.maxY - screen.visibleFrame.maxY)
        // One point taller than the bar, so the top row of pixels (y == maxY) counts as inside it too.
        return CGRect(x: screen.frame.minX, y: screen.frame.maxY - height, width: screen.frame.width, height: height + 1)
    }

    // Open menus, plus windows macOS draws in front of the overlay although their level is lower,
    // like the password prompts from SecurityAgent (layer 1000 against the overlay's 1002).
    // Over these the real cursor shows and clicks go through. Windows at the same or a higher level,
    // like CleanShot X's full-screen layer, are in front by ordinary window ordering; they don't
    // count, as before this check existed. Returns all of them, and separately the ones covering the overlay.
    private static func openMenus(overlay: Int, overlayLevel: Int) -> (all: [CGRect], covering: [CGRect]) {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else {
            return ([], [])
        }
        let menuLevel = Int(CGWindowLevelForKey(.popUpMenuWindow))
        let me = Int(getpid())
        var inFront = true
        var rects: [CGRect] = []
        var coveringRects: [CGRect] = []
        // The list runs front to back, so everything before the overlay is drawn over it.
        for info in list {
            if (info[kCGWindowNumber as String] as? Int) == overlay {
                inFront = false
                continue
            }
            guard let layer = info[kCGWindowLayer as String] as? Int,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary) else {
                continue
            }
            if layer == menuLevel {
                rects.append(rect)
            }
            if inFront && layer < overlayLevel && (info[kCGWindowOwnerPID as String] as? Int) != me {
                coveringRects.append(rect)
            }
            // The screenshot tool draws its crosshair and selection with the real cursor, above the
            // overlay, so it gets the real cursor back wherever it is open.
            if (info[kCGWindowOwnerName as String] as? String) == "screencaptureui" {
                coveringRects.append(rect)
            }
        }
        // Not listed while it is off the active Space (during a Space switch): then nothing is in front of it.
        if inFront {
            coveringRects = []
        }
        rects += coveringRects
        return (rects, coveringRects)
    }

    private static func cgPoint(_ p: CGPoint) -> CGPoint {
        let primaryH = NSScreen.screens.first?.frame.height ?? 0
        return CGPoint(x: p.x, y: primaryH - p.y)
    }

    private func checkPermission() {
        guard !inputTap.isInstalled, Date().timeIntervalSince(lastPermissionCheck) > 1 else {
            return
        }
        lastPermissionCheck = Date()
        guard AXIsProcessTrusted(), inputTap.install() else {
            return
        }
        Log.write("permission granted while running; tap installed")
        inputTap.setActive(true)
        toolbar.setNeedsPermission(false)
    }

    private static func cgRect(_ r: CGRect) -> CGRect {
        let primaryH = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: r.minX, y: primaryH - r.maxY, width: r.width, height: r.height)
    }

    private func currentScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    private func runTimer(every interval: TimeInterval) {
        if timer != nil && interval == timerInterval {
            return
        }
        timer?.invalidate()
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.tick()
        }
        if interval == OverlayController.idleInterval {
            t.tolerance = interval * 0.5   // let macOS batch idle wakeups
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        timerInterval = interval
    }

    private func noteButtonEvent() {
        lastButtonEvent = Date()
        wake()
    }

    private var restCheck: DispatchWorkItem?
    private var lastPresenting = true

    /// Brings a resting hand back and starts the wait before it may fade again.
    private func noteMovement() {
        armView.setResting(false)
        scheduleRestCheck(after: Preferences.restFadeSeconds)
    }

    private func scheduleRestCheck(after delay: TimeInterval) {
        guard restCheck == nil else {
            return
        }
        let item = DispatchWorkItem { [weak self] in
            self?.restCheck = nil
            self?.checkRest()
        }
        restCheck = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    // In pointer mode the hand is the everyday cursor, so it fades while the mouse rests. In tap mode
    // (presenting) it stays, because holding still is how you point at something.
    private func checkRest() {
        guard isActive, Preferences.restFade, Preferences.pointerMode else {
            return
        }
        let wait = Preferences.restFadeSeconds - Date().timeIntervalSince(stillSince)
        if wait > 0.02 {
            scheduleRestCheck(after: wait)
            return
        }
        guard !lastPresenting, downPoint == nil, !armView.held, !armView.ink.isDrawing, !normalCursor else {
            return
        }
        armView.setResting(true)
    }

    private func wake() {
        stillSince = Date()
        noteMovement()
        guard isActive, timerInterval != OverlayController.busyInterval else {
            return
        }
        removeIdleMonitors()
        runTimer(every: OverlayController.busyInterval)
        tick()
    }

    private func updatePace(busy: Bool) {
        if timerInterval == OverlayController.idleInterval {
            if busy {
                wake()
                return
            }
            let asleep = Date().timeIntervalSince(stillSince) > OverlayController.sleepAfter
            if asleep && !toolbar.revealed && downPoint == nil && !armView.isSettling {
                timer?.invalidate()
                timer = nil
                timerInterval = 0
            }
            return
        }
        let still = Date().timeIntervalSince(stillSince) > OverlayController.idleAfter
        guard still, !busy, !armView.held, !armView.isSettling, !armView.ink.isDrawing else {
            return
        }
        installIdleMonitors()
        runTimer(every: OverlayController.idleInterval)
    }

    private func installIdleMonitors() {
        guard idleMonitors.isEmpty else {
            return
        }
        let events: NSEvent.EventTypeMask = [
            .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .leftMouseDown, .rightMouseDown, .otherMouseDown, .flagsChanged,
        ]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] _ in
            self?.wake()
        }) {
            idleMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            self?.wake()
            return event
        }) {
            idleMonitors.append(local)
        }
    }

    private func removeIdleMonitors() {
        idleMonitors.forEach(NSEvent.removeMonitor)
        idleMonitors = []
    }

    /// One frame of the pointer timer. Not private, for E2ETest.
    func tick() {
        let mouse = NSEvent.mouseLocation
        guard let screen = currentScreen() else {
            return
        }

        if currentFrame != screen.frame {
            let moving = currentFrame != nil
            // Text being typed goes on the display it was started on, so place it before leaving.
            if moving {
                textEditor.commit()
            }
            currentFrame = screen.frame
            if moving {
                release()
                revealUntil = Date().addingTimeInterval(1.5)
            }
            switchBoard(to: screen)
            window.setFrame(screen.frame, display: false)
            armView.frame = NSRect(origin: .zero, size: screen.frame.size)
            toolbar.place(on: screen)
            armView.loupe.follow(screen)
        }

        if mouse != lastMouse {
            lastMouse = mouse
            stillSince = Date()
            noteMovement()
        }

        let zones = updateZones(mouse: mouse, screen: screen)
        lastPresenting = zones.presenting
        let tool = armView.ink.tool
        // The badge shows what a click will do, and keeps out of the way while you press and draw.
        armView.setToolBadge(zones.presenting && !normalCursor && !shooting && downPoint == nil ? tool.symbol : nil)
        let undoKeys = isActive && !inputTap.clickThrough && !textEditor.isEditing
        if inputTap.undoKeys != undoKeys {
            inputTap.undoKeys = undoKeys
        }
        let overDock = DockArea.contains(OverlayController.cgPoint(mouse))
        let catchMouse = overDock && inputTap.isInstalled && !normalCursor && zones.presenting
        if window.ignoresMouseEvents == catchMouse {
            window.ignoresMouseEvents = !catchMouse
        }
        let urgent = zones.urgent || Date() < guardCursorUntil
        CursorHider.watcherEnabled = !overDock
        if !normalCursor {
            CursorHider.reassert(fighting: overDock, urgent: urgent)
        }
        checkPermission()

        let local = CGPoint(x: mouse.x - screen.frame.origin.x, y: mouse.y - screen.frame.origin.y)
        armView.aim(cursor: local)
        guard downPoint != nil else {
            // Resting over the Dock would keep the full-speed timer running for as long as the mouse
            // sat there. Give up after a few still seconds; moving again wakes everything.
            let lingering = Date().timeIntervalSince(stillSince) > OverlayController.sleepAfter
            let busy = (!lingering && (overDock || (!normalCursor && urgent))) || CursorHider.recentlyHidden
            updatePace(busy: busy)
            return
        }
        let down = CGEventSource.buttonState(.hidSystemState, button: .left)
        if down {
            buttonSeenDown = true
        }
        if buttonSeenDown && !down {
            release()
            return
        }
        drag()
    }
}
