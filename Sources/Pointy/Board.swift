import AppKit

/// What the whiteboard shows behind the ink.
enum WhiteboardStyle: String, CaseIterable {
    case white, black, glass

    var title: String {
        switch self {
        case .white: return "White"
        case .black: return "Black"
        case .glass: return "Glass: blur what is behind"
        }
    }
}

/// One display's drawings and whiteboard. The overlay window follows the pointer from display to display,
/// so the display it is on draws its ink there. Every other display keeps its ink here, in a window of
/// its own under the toolbar, so a drawing stays on a shared screen while you look at another one.
/// The whiteboard has a drawing of its own: closing the board puts the screen's drawing back.
final class Board {
    let display: CGDirectDisplayID
    /// The drawing over the screen, and the drawing on the whiteboard.
    let screenInk = Ink()
    let boardInk = Ink()
    private(set) var style: WhiteboardStyle?
    var ink: Ink { style == nil ? screenInk : boardInk }

    private let window: NSWindow
    private let backdrop = NSView()
    private var glass: NSView?
    private let inkHost = NSView()

    init(screen: NSScreen, display: CGDirectDisplayID) {
        self.display = display
        window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        // Over apps, under the toolbar (one higher) and the overlay with the hand and the live ink (two higher).
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        let root = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        root.wantsLayer = true
        window.contentView = root
        for view in [backdrop, inkHost] {
            view.wantsLayer = true
            view.frame = root.bounds
            view.autoresizingMask = [.width, .height]
            root.addSubview(view)
        }
        backdrop.isHidden = true
        inkHost.layer?.masksToBounds = false
        for ink in [screenInk, boardInk] {
            ink.scale = screen.backingScaleFactor
        }
    }

    /// Shows or hides the window, and keeps it on its display when displays are rearranged.
    func show(on screen: NSScreen?) {
        guard let screen = screen else {
            window.orderOut(nil)
            return
        }
        if window.frame != screen.frame {
            window.setFrame(screen.frame, display: false)
        }
        window.rejoinAllSpaces()
        window.orderFrontRegardless()
    }

    func hide() {
        window.orderOut(nil)
    }

    /// Keeps `ink` on this display while the pointer is elsewhere, or takes it back when it returns.
    func park(_ ink: Ink?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        inkHost.layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        if let ink = ink {
            ink.select(nil)
            inkHost.layer?.addSublayer(ink.layer)
        }
        CATransaction.commit()
    }

    func setStyle(_ newStyle: WhiteboardStyle?) {
        style = newStyle
        glass?.removeFromSuperview()
        glass = nil
        backdrop.isHidden = newStyle == nil
        switch newStyle {
        case .white:
            backdrop.layer?.backgroundColor = NSColor.white.cgColor
        case .black:
            backdrop.layer?.backgroundColor = NSColor(white: 0.07, alpha: 1).cgColor
        case .glass:
            // A heavy blur of the apps behind, lightly tinted, so the screen stays recognisable but
            // nothing on it competes with the ink. It follows the system's light or dark appearance.
            backdrop.layer?.backgroundColor = nil
            let view: NSView
            if #available(macOS 26.0, *) {
                let g = NSGlassEffectView(frame: backdrop.bounds)
                g.style = .regular
                view = g
            } else {
                let v = NSVisualEffectView(frame: backdrop.bounds)
                v.material = .fullScreenUI
                v.blendingMode = .behindWindow
                v.state = .active
                view = v
            }
            view.autoresizingMask = [.width, .height]
            backdrop.addSubview(view)
            glass = view
        case nil:
            break
        }
    }

    /// Both drawings and the whiteboard go, for turning Pointy off.
    func reset() {
        park(nil)
        screenInk.clear()
        boardInk.clear()
        setStyle(nil)
        hide()
    }

    static func displayID(_ screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDirectDisplayID($0.uint32Value) }
    }
}
