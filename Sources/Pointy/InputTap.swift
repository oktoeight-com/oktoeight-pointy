import AppKit

final class InputTap {
    var onMouseDown: (() -> Void)?
    var onInteractDown: (() -> Void)?
    var onInteractUp: (() -> Void)?
    var onMouseUp: (() -> Void)?
    var onLeftDragged: (() -> Void)?
    var onPassThroughPress: ((CGPoint) -> Void)?
    var onScreenLocked: (() -> Void)?
    /// A screenshot shortcut started (true) or the capture ended (false).
    var onCapture: ((Bool) -> Void)?
    /// ⌘Z (false) or ⇧⌘Z (true) while `undoKeys` is on.
    var onUndoKey: ((Bool) -> Void)?
    /// A shortcut or a modifier-click that reaches an app, for the on-screen display. Typing never comes here.
    var onKeystroke: ((Keystroke) -> Void)?
    /// A ⌥-scroll while `loupeScroll` is on, in points: positive to magnify more.
    var onLoupeScroll: ((CGFloat) -> Void)?
    /// A scroll that goes on to the app, at most every tenth of a second.
    var onScroll: (() -> Void)?
    /// When `onScroll` last went out; only read and written on the tap's thread.
    private var lastScrollNote = Date.distantPast

    /// Takes ⌥-scrolls to change the loupe's magnification, while the loupe is on.
    var loupeScroll: Bool {
        get { lock.withLock { state.loupeScroll } }
        set { lock.withLock { state.loupeScroll = newValue } }
    }

    /// Takes ⌘Z and ⇧⌘Z for the drawing, while clicks tap and draw rather than reach apps.
    var undoKeys: Bool {
        get { lock.withLock { state.undoKeys } }
        set { lock.withLock { state.undoKeys = newValue } }
    }

    /// Shared with the tap's thread, so read and written under `lock`.
    private struct State {
        var active = false
        var passThroughRects: [CGRect] = []
        var interactKey: CGEventFlags = []
        var interactPress = false
        var clickThrough = false
        var capture: Capture?
        var captureKeys: [CaptureKey] = []
        var undoKeys = false
        var loupeScroll = false
    }

    /// While a screenshot tool runs, it gets the real cursor and every click. ⌘⇧4 ends with the click or
    /// drag that takes the shot; ⌘⇧5 opens a panel that needs several clicks, so it ends on Esc, Return
    /// or a timeout. CleanShot and other tools that take over these shortcuts work the same way.
    private struct Capture {
        let endsOnMouseUp: Bool
        let started: Date
    }

    /// A shortcut that starts a screenshot, and whether the shot ends with the next click or drag.
    struct CaptureKey {
        let keyCode: Int64
        let flags: CGEventFlags
        let endsOnMouseUp: Bool
    }

    /// macOS's own ⌘⇧4 and ⌘⇧5, plus the shortcuts set in CleanShot X, read each time the pointer
    /// turns on so a changed shortcut is picked up.
    static func captureKeys() -> [CaptureKey] {
        var keys = [
            CaptureKey(keyCode: 21, flags: [.maskCommand, .maskShift], endsOnMouseUp: true),   // ⌘⇧4
            CaptureKey(keyCode: 23, flags: [.maskCommand, .maskShift], endsOnMouseUp: false),  // ⌘⇧5
        ]
        // CleanShot keeps each shortcut as JSON with Carbon key and modifier codes. All-in-one and
        // recording need several clicks; the others end with the click or drag that takes the shot.
        guard let cleanShot = UserDefaults(suiteName: "pl.maketheweb.cleanshotx") else {
            return keys
        }
        for (name, value) in cleanShot.dictionaryRepresentation() where name.hasPrefix("LAVA") {
            let data = (value as? Data) ?? (value as? String)?.data(using: .utf8)
            guard let json = data.flatMap({ try? JSONSerialization.jsonObject(with: $0) }) as? [String: Any],
                  let key = json["carbonKey"] as? Int, let mods = json["carbonModifiers"] as? Int else {
                continue
            }
            var flags: CGEventFlags = []
            if mods & 256 != 0 { flags.insert(.maskCommand) }
            if mods & 512 != 0 { flags.insert(.maskShift) }
            if mods & 2048 != 0 { flags.insert(.maskAlternate) }
            if mods & 4096 != 0 { flags.insert(.maskControl) }
            let manyClicks = name.contains("AllInOne") || name.contains("record") || name.contains("Record")
            keys.append(CaptureKey(keyCode: Int64(key), flags: flags, endsOnMouseUp: !manyClicks))
        }
        return keys
    }

    var captureKeys: [CaptureKey] {
        get { lock.withLock { state.captureKeys } }
        set { lock.withLock { state.captureKeys = newValue } }
    }
    var capturing: Bool {
        lock.withLock { state.capture != nil }
    }

    private let lock = NSLock()
    private var state = State()

    var passThroughRects: [CGRect] {
        get { lock.withLock { state.passThroughRects } }
        set { lock.withLock { state.passThroughRects = newValue } }
    }

    private var active: Bool {
        get { lock.withLock { state.active } }
        set { lock.withLock { state.active = newValue } }
    }

    var interactKey: CGEventFlags {
        get { lock.withLock { state.interactKey } }
        set { lock.withLock { state.interactKey = newValue } }
    }

    /// Latched by double-tapping Shift, or on from the start in pointer mode: clicks reach the app.
    /// Holding the interact key flips it, so a held key then makes taps and draws.
    var clickThrough: Bool {
        get { lock.withLock { state.clickThrough } }
        set { lock.withLock { state.clickThrough = newValue } }
    }

    var interactPressing: Bool {
        lock.withLock { state.interactPress }
    }

    private var passingThrough = false
    private(set) var maxWaitMs: Double = 0
    private var tap: CFMachPort?
    private var thread: Thread?

    private(set) var isInstalled = false

    @discardableResult
    func install() -> Bool {
        guard tap == nil else {
            return true
        }

        let mask: CGEventMask =
            (1 << CGEventType.leftMouseDown.rawValue) |
            (1 << CGEventType.leftMouseUp.rawValue) |
            (1 << CGEventType.rightMouseDown.rawValue) |
            (1 << CGEventType.rightMouseUp.rawValue) |
            (1 << CGEventType.otherMouseDown.rawValue) |
            (1 << CGEventType.otherMouseUp.rawValue) |
            (1 << CGEventType.leftMouseDragged.rawValue) |
            (1 << CGEventType.rightMouseDragged.rawValue) |
            (1 << CGEventType.otherMouseDragged.rawValue) |
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.scrollWheel.rawValue)

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon in
                guard let refcon = refcon else {
                    return Unmanaged.passUnretained(event)
                }
                let me = Unmanaged<InputTap>.fromOpaque(refcon).takeUnretainedValue()
                return me.handle(type: type, event: event)
            },
            userInfo: refcon
        ) else {
            return false
        }
        CGEvent.tapEnable(tap: tap, enable: false)

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "Pointy event tap"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()

        self.tap = tap
        self.thread = thread
        isInstalled = true
        return true
    }

    func setActive(_ value: Bool) {
        lock.withLock {
            state.active = value
            state.interactPress = false
            state.capture = nil
        }
        guard let tap = tap else {
            return
        }
        CGEvent.tapEnable(tap: tap, enable: value)
    }

    func simulate(_ type: CGEventType) {
        guard let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: .zero, mouseButton: .left) else {
            return
        }
        let was = active
        active = true
        _ = handle(type: type, event: event)
        active = was
    }

    func resetWait() {
        maxWaitMs = 0
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if event.timestamp > 0 {
            let wait = Double(DispatchTime.now().uptimeNanoseconds &- event.timestamp) / 1_000_000
            if wait < 600_000 {
                maxWaitMs = max(maxWaitMs, wait)
            }
        }
        // One read of the shared state per event.
        let current = lock.withLock { state }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if type == .tapDisabledByTimeout {
                Log.write("event tap was disabled by a timeout; re-enabled")
            }
            if current.active, let tap = tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        guard current.active else {
            return Unmanaged.passUnretained(event)
        }

        if type == .keyDown {
            let flags = event.flags.intersection([.maskCommand, .maskShift, .maskControl, .maskAlternate])
            noteKeystroke(event, flags: flags, current: current)
            if current.undoKeys, current.capture == nil, event.getIntegerValueField(.keyboardEventKeycode) == 6,
               flags == .maskCommand || flags == [.maskCommand, .maskShift] {
                let redo = flags.contains(.maskShift)
                DispatchQueue.main.async { [weak self] in self?.onUndoKey?(redo) }
                return nil
            }
            noteKey(event, capturing: current.capture != nil, keys: current.captureKeys)
            return Unmanaged.passUnretained(event)
        }
        if type == .scrollWheel {
            let flags = event.flags.intersection([.maskCommand, .maskShift, .maskControl, .maskAlternate])
            guard current.loupeScroll, flags == .maskAlternate else {
                if Date().timeIntervalSince(lastScrollNote) > 0.1 {
                    lastScrollNote = Date()
                    DispatchQueue.main.async { [weak self] in self?.onScroll?() }
                }
                return Unmanaged.passUnretained(event)
            }
            let delta = CGFloat(event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1))
            if delta != 0 {
                DispatchQueue.main.async { [weak self] in self?.onLoupeScroll?(delta) }
            }
            return nil
        }
        if let capture = current.capture {
            let isUp = type == .leftMouseUp || type == .rightMouseUp || type == .otherMouseUp
            if (isUp && capture.endsOnMouseUp) || Date().timeIntervalSince(capture.started) > 60 {
                setCapture(nil)
            }
            return Unmanaged.passUnretained(event)
        }

        let isDown = type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown
        let isUp = type == .leftMouseUp || type == .rightMouseUp || type == .otherMouseUp
        let key = current.interactKey
        var interactPress = current.interactPress
        if isDown {
            let viaKey = !key.isEmpty && (event.flags.contains(key) || CGEventSource.flagsState(.hidSystemState).contains(key))
            if viaKey != current.clickThrough {
                interactPress = true
                lock.withLock { state.interactPress = true }
                DispatchQueue.main.async { [weak self] in self?.onInteractDown?() }
            }
        }
        if interactPress {
            event.flags.remove(key)
            // The app gets the click without the interact key, so that is what shows.
            if type == .leftMouseDown || type == .rightMouseDown, Keystroke.worthShowing(clickFlags: event.flags) {
                let stroke = Keystroke.click(right: type == .rightMouseDown, flags: event.flags)
                DispatchQueue.main.async { [weak self] in self?.onKeystroke?(stroke) }
            }
            if isUp {
                lock.withLock { state.interactPress = false }
                DispatchQueue.main.async { [weak self] in self?.onInteractUp?() }
            }
            return Unmanaged.passUnretained(event)
        }

        if isDown {
            passingThrough = current.passThroughRects.contains { $0.contains(event.location) }
            if passingThrough {
                let location = event.location
                DispatchQueue.main.async { [weak self] in self?.onPassThroughPress?(location) }
            }
        }
        if passingThrough {
            if isUp {
                passingThrough = false
            }
            return Unmanaged.passUnretained(event)
        }

        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            if InputTap.screenLocked {
                DispatchQueue.main.async { [weak self] in self?.onScreenLocked?() }
                return Unmanaged.passUnretained(event)
            }
            DispatchQueue.main.async { [weak self] in self?.onMouseDown?() }
            return nil
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            if InputTap.screenLocked {
                return Unmanaged.passUnretained(event)
            }
            DispatchQueue.main.async { [weak self] in self?.onMouseUp?() }
            return nil
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            if type == .leftMouseDragged {
                DispatchQueue.main.async { [weak self] in self?.onLeftDragged?() }
            }
            event.type = .mouseMoved
            return Unmanaged.passUnretained(event)
        default:
            return Unmanaged.passUnretained(event)
        }
    }

    /// Passes shortcuts on for the on-screen display, but not while a screenshot runs or the shortcut
    /// that starts one, so the display never lands in the shot.
    private func noteKeystroke(_ event: CGEvent, flags: CGEventFlags, current: State) {
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        guard current.capture == nil, Keystroke.worthShowing(code: code, flags: flags),
              !current.captureKeys.contains(where: { $0.keyCode == code && $0.flags == flags }) else {
            return
        }
        let stroke = Keystroke.key(code: code, flags: flags, isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
        DispatchQueue.main.async { [weak self] in self?.onKeystroke?(stroke) }
    }

    private func noteKey(_ event: CGEvent, capturing: Bool, keys: [CaptureKey]) {
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        if capturing {
            if code == 53 || code == 36 {   // Esc, Return
                setCapture(nil)
            }
            return
        }
        let flags = event.flags.intersection([.maskCommand, .maskShift, .maskControl, .maskAlternate])
        if let key = keys.first(where: { $0.keyCode == code && $0.flags == flags }) {
            setCapture(Capture(endsOnMouseUp: key.endsOnMouseUp, started: Date()))
        }
    }

    private func setCapture(_ capture: Capture?) {
        lock.withLock { state.capture = capture }
        let on = capture != nil
        DispatchQueue.main.async { [weak self] in self?.onCapture?(on) }
    }

    // Backstop for lock paths that don't post com.apple.screenIsLocked.
    static var screenLocked: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else {
            return false
        }
        return session["CGSSessionScreenIsLocked"] as? Bool ?? false
    }
}
