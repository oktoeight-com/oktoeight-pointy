import CoreGraphics
import Foundation

enum CursorHider {
    private static var hidden = false
    /// Guards the hide state, which the main thread and the watcher both change.
    private static let lock = NSRecursiveLock()

    private typealias MainConn = @convention(c) () -> Int32
    private typealias SetProp = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32

    private static let backgroundHidingSymbols: (MainConn, SetProp)? = {
        guard let handle = dlopen(nil, RTLD_NOW) else {
            return nil
        }
        guard let mainConnSym = dlsym(handle, "CGSMainConnectionID"),
              let setPropSym = dlsym(handle, "CGSSetConnectionProperty") else {
            return nil
        }
        return (unsafeBitCast(mainConnSym, to: MainConn.self), unsafeBitCast(setPropSym, to: SetProp.self))
    }()

    static func enableBackgroundHiding() {
        guard let (mainConn, setProp) = backgroundHidingSymbols else {
            return
        }
        let cid = mainConn()
        _ = setProp(cid, cid, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }

    static func hide() {
        lock.lock()
        defer { lock.unlock() }
        guard !hidden else {
            return
        }
        hidden = true
        hideCount = 1
        hiddenAt = Date()
        lastSeed = cursorSeed?() ?? 0
        CGDisplayHideCursor(CGMainDisplayID())
        startWatcher()
    }

    static func show() {
        lock.lock()
        defer { lock.unlock() }
        guard hidden else {
            return
        }
        hidden = false
        for _ in 0..<hideCount {
            CGDisplayShowCursor(CGMainDisplayID())
        }
        hideCount = 0
    }

    /// Off while the mouse is over the Dock, which owns the cursor there and can't be out-hidden.
    static var watcherEnabled: Bool {
        get { lock.withLock { watcherOn } }
        set { lock.withLock { watcherOn = newValue } }
    }

    private static var watcherOn = true
    private static var watcher: Thread?

    // Apps show the cursor again whenever they change its shape, for example over a link or text in
    // pointer mode. The main thread's tick can take up to a frame to notice, so the cursor flashes
    // through the hand. This thread checks every millisecond while the mouse moves, and re-hides the
    // cursor at once, usually before the screen draws it. It rests while the mouse is still.
    private static func startWatcher() {
        guard watcher == nil else {
            return
        }
        let t = Thread {
            var lastMouse = CGPoint(x: -1, y: -1)
            var movedAt = Date.distantPast
            while true {
                // Decide to stop under the lock, so a hide() racing with the exit starts a new watcher.
                let stop: Bool = lock.withLock {
                    if !hidden {
                        watcher = nil
                    }
                    return !hidden
                }
                if stop {
                    break
                }
                let mouse = CGEvent(source: nil)?.location ?? .zero
                if mouse != lastMouse {
                    lastMouse = mouse
                    movedAt = Date()
                }
                let moving = Date().timeIntervalSince(movedAt) < 0.5
                if moving {
                    rehideIfChanged()
                }
                usleep(moving ? 1_000 : 20_000)
            }
        }
        t.name = "Pointy cursor watcher"
        t.qualityOfService = .userInteractive
        watcher = t
        t.start()
    }

    /// Hidden less than a second ago, while macOS may still put the cursor back.
    static var recentlyHidden: Bool {
        lock.withLock { hidden && Date().timeIntervalSince(hiddenAt) < 1 }
    }

    private static var hideCount = 0
    private static var lastSeed: Int32 = 0
    private static var lastReassert = Date.distantPast
    private static var hiddenAt = Date.distantPast

    private static let cursorSeed: (() -> Int32)? = {
        typealias Seed = @convention(c) () -> Int32
        guard let handle = dlopen(nil, RTLD_NOW), let sym = dlsym(handle, "CGSCurrentCursorSeed") else {
            return nil
        }
        return unsafeBitCast(sym, to: Seed.self)
    }()

    static func reassert(fighting: Bool = false, urgent: Bool = false) {
        lock.lock()
        defer { lock.unlock() }
        guard hidden else {
            return
        }
        let seed = cursorSeed?() ?? 0
        let interval = urgent ? 0 : fighting ? 0.03 : recentlyHidden ? 0.05 : 1.0
        guard seed != lastSeed || Date().timeIntervalSince(lastReassert) > interval else {
            return
        }
        lastSeed = seed
        lastReassert = Date()
        rehide()
    }

    // Hiding only works from the main thread (a hide from another thread is ignored, but its paired
    // show isn't), so the watcher hands the re-hide to the main queue the moment the cursor changes.
    private static var rehidePending = false

    private static func rehideIfChanged() {
        lock.lock()
        defer { lock.unlock() }
        let seed = cursorSeed?() ?? 0
        guard hidden, watcherOn, !rehidePending, seed != lastSeed else {
            return
        }
        rehidePending = true
        DispatchQueue.main.async {
            lock.withLock { rehidePending = false }
            reassert(urgent: true)
        }
    }

    // Never pair a re-hide with a show to keep the count down: when an app takes the cursor, macOS
    // resets this app's hide count, so the show would undo the only hide that counts and leave the
    // cursor on screen. show() undoes every counted hide instead; extra shows do nothing.
    private static func rehide() {
        enableBackgroundHiding()
        CGDisplayHideCursor(CGMainDisplayID())
        hideCount += 1
    }
}
