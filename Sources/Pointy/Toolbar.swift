import AppKit

final class Toolbar {
    var onPick: ((PointerStyle) -> Void)?
    var onTool: ((InkTool) -> Void)?
    var onClear: (() -> Void)?
    var onUndo: (() -> Void)?
    var onRedo: (() -> Void)?
    var onSpotlight: (() -> Void)?
    /// Opens the whiteboard in a style, or closes it with nil.
    var onWhiteboard: ((WhiteboardStyle?) -> Void)?
    var onLoupe: (() -> Void)?
    /// Takes a screenshot: to a file when true, else to the clipboard.
    var onScreenshot: ((Bool) -> Void)?
    var onToggleClicks: (() -> Void)?
    var onHide: (() -> Void)?
    var onExit: (() -> Void)?
    var onFixPermission: (() -> Void)?

    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    /// Runs `onPress` when clicked, and takes the first click although its panel never becomes key.
    private class Button: NSButton {
        var onPress: (() -> Void)?
        /// Shows and hides the toolbar's own tooltip; set by the toolbar.
        static var onHover: ((Button, Bool) -> Void)?

        /// What the toolbar's tooltip says. Kept from AppKit, whose tooltips look nothing like the
        /// toolbar and don't show while Pointy isn't the active app.
        var tip: String?
        override var toolTip: String? {
            get { nil }
            set { tip = newValue }
        }

        override init(frame: NSRect) {
            super.init(frame: frame)
            target = self
            action = #selector(pressed)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) not used")
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        @objc private func pressed() {
            onPress?()
        }

        /// Lit while selected or while its tray is open. Hover and selection draw the same rounded
        /// square in the middle of the button, so every button lights up the same size.
        var lit = false {
            didSet {
                guard lit != oldValue else {
                    return
                }
                litLayer.isHidden = !lit
                placeLayers()
            }
        }
        private let litLayer: CALayer = {
            let l = CALayer()
            l.backgroundColor = NSColor(white: 1, alpha: 0.18).cgColor
            l.isHidden = true
            return l
        }()

        override func layout() {
            super.layout()
            placeLayers()
        }

        private func placeLayers() {
            guard let layer = layer else {
                return
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if litLayer.superlayer == nil {
                layer.insertSublayer(litLayer, at: 0)
            }
            let side = min(layer.bounds.width, layer.bounds.height)
            let square = CGRect(x: (layer.bounds.width - side) / 2, y: (layer.bounds.height - side) / 2, width: side, height: side)
            for l in [litLayer, hoverLayer] {
                l.frame = square
                l.cornerRadius = side >= 34 ? 10 : side / 2
            }
            CATransaction.commit()
        }

        // The hand hides the real cursor, so a button lights up under it, and a bit more while pressed.
        // The panel is never key, so the tracking area has to work in an inactive app.
        private let hoverLayer = CALayer()
        private var hoverArea: NSTrackingArea?

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let area = hoverArea {
                removeTrackingArea(area)
            }
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                      owner: self)
            addTrackingArea(area)
            hoverArea = area
        }

        override func mouseEntered(with event: NSEvent) {
            setHover(0.12)
            Button.onHover?(self, true)
        }

        override func mouseExited(with event: NSEvent) {
            setHover(0)
            Button.onHover?(self, false)
        }

        override func mouseDown(with event: NSEvent) {
            Button.onHover?(self, false)
            setHover(0.24)
            super.mouseDown(with: event)   // tracks the press until the button is let go
            let inside = window.map { bounds.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false
            setHover(inside ? 0.12 : 0)
        }

        func setHover(_ alpha: CGFloat) {
            guard let layer = layer else {
                return
            }
            if hoverLayer.superlayer == nil {
                hoverLayer.backgroundColor = NSColor.white.cgColor
                layer.addSublayer(hoverLayer)
            }
            placeLayers()
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.1)
            hoverLayer.opacity = Float(alpha)
            CATransaction.commit()
        }
    }

    private let panel: Panel
    private let stack = NSStackView()
    /// The hand in use. Clicking it opens the picker with every hand.
    private let handButton = Toolbar.makeButton(tip: "Pointer")
    private var pickerButtons: [PointerStyle: Button] = [:]
    private var current: PointerStyle?
    private var toolButtons: [InkTool: Button] = [:]
    private let inkButton = Toolbar.makeButton(tip: "Ink colour")
    private var swatches: [InkChoice: Button] = [:]
    private var sizeButtons: [(size: Double, button: Button)] = []
    /// The pen sizes the ink tray offers, the same as in Settings.
    static let penSizes: [(title: String, size: Double)] = [("Thin", 0.55), ("Medium", 1), ("Thick", 1.9)]
    /// The small panel above the toolbar: the ink colours and sizes, or the ways lines fade.
    private enum TrayKind {
        case ink, fade, font, hands, screenshot, shape, whiteboard, loupe
    }
    private var openTray: TrayKind?
    private var inkOpen: Bool { openTray == .ink }
    private let fadeButton = Toolbar.makeButton(symbol: "timer", tip: "How lines fade")
    private var fadeButtons: [(seconds: Double, button: Button)] = []
    private var fontButtons: [TextFont: Button] = [:]
    private let cursorButton = Toolbar.makeButton(symbol: "cursorarrow", tip: "Use your apps")
    private let undoButton = Toolbar.makeButton(symbol: "arrow.uturn.backward", tip: "Undo  (⌘Z)")
    private let redoButton = Toolbar.makeButton(symbol: "arrow.uturn.forward", tip: "Redo  (⇧⌘Z)")
    private let spotlightButton = Toolbar.makeButton(symbol: "flashlight.off.fill", tip: "Spotlight: dim everything but the pointer")
    private let loupeButton = Toolbar.makeButton(symbol: "magnifyingglass", tip: "Loupe: magnify under the pointer  (\(Preferences.loupeShortcut.display))")
    private let cameraButton = Toolbar.makeButton(symbol: "camera.viewfinder", tip: "Screenshot with your drawing")
    private let whiteboardButton = Toolbar.makeButton(symbol: "rectangle.inset.filled", tip: "Whiteboard  (\(Preferences.whiteboardShortcut.display))")
    private var whiteboard: WhiteboardStyle?
    private var loupeOn = false
    private let keysButton = Toolbar.makeButton(symbol: "keyboard", tip: "Show shortcuts on screen")
    private var zoomButtons: [(value: Double, button: Button)] = []
    /// The magnifications the loupe's tray offers; ⌥-scroll and Settings reach the ones between.
    private static let zooms: [Double] = [1.5, 2, 3, 4]
    private var whiteboardButtons: [WhiteboardStyle: Button] = [:]
    private var shapeButtons: [InkTool: Button] = [:]
    private var clicksThrough = false
    private var currentTool = InkTool.pen
    /// How lines fade, the same choices as in Settings. A label is drawn as text, a symbol as an icon.
    static let fadeChoices: [(title: String, seconds: Double, label: String?, symbol: String?)] = [
        ("After 1 second", 1, "1s", nil),
        ("After 3 seconds", 3, "3s", nil),
        ("After 6 seconds", 6, "6s", nil),
        ("After 10 seconds", 10, "10s", nil),
        ("Keep until cleared", 0, nil, "infinity"),
        ("Trail behind the pen", Preferences.trailFade, nil, "point.topleft.down.to.point.bottomright.curvepath"),
    ]
    private let permissionButton = Button()
    private(set) var revealed = false

    private let tray: Panel
    private let trayStack = NSStackView()
    private var hint: Panel?
    private var hintHide: DispatchWorkItem?
    /// The tooltip for the button under the pointer, in the toolbar's own dark glass.
    private let tipPanel: Panel
    private let tipRow = NSStackView()
    private var tipShow: DispatchWorkItem?
    /// Until then, moving to another button shows its tooltip at once rather than after the pause.
    private var tipWarmUntil = Date.distantPast

    var frame: CGRect { openTray != nil ? panel.frame.union(tray.frame) : panel.frame }

    init() {
        panel = Toolbar.makePanel(size: CGSize(width: 300, height: 56), radius: 16, row: stack, spacing: 6,
                                  insets: NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10), interactive: true)
        tray = Toolbar.makePanel(size: CGSize(width: 200, height: 40), radius: 14, row: trayStack, spacing: 2,
                                 insets: NSEdgeInsets(top: 5, left: 6, bottom: 5, right: 6), interactive: true)
        tipPanel = Toolbar.makePanel(size: CGSize(width: 120, height: 28), radius: 9, row: tipRow, spacing: 6,
                                     insets: NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10), interactive: false)
        Button.onHover = { [weak self] button, inside in
            if inside {
                self?.scheduleTip(for: button)
            } else {
                self?.hideTip()
            }
        }

        handButton.onPress = { [weak self] in
            self?.toggleHands()
        }
        stack.addArrangedSubview(handButton)
        stack.addArrangedSubview(Toolbar.divider())
        cursorButton.onPress = { [weak self] in
            self?.onToggleClicks?()
        }
        stack.addArrangedSubview(cursorButton)
        // The ellipse shares the rectangle's button, which draws whichever shape was picked last.
        for tool in InkTool.allCases where tool != .ellipse {
            let b = Toolbar.makeButton(symbol: tool.symbol, tip: tool == .rectangle ? Toolbar.shapeTip : tool.title)
            b.onPress = { [weak self] in
                guard let self = self else {
                    return
                }
                self.onTool?(tool == .rectangle ? Preferences.shapeTool : tool)
                // The text tool's fonts and the shapes open with their button, and a second click closes them.
                let own: TrayKind? = tool == .text ? .font : tool == .rectangle ? .shape : nil
                if let own = own {
                    self.setTray(self.openTray == own ? nil : own)
                } else if self.openTray == .font || self.openTray == .shape {
                    self.setTray(nil)
                }
            }
            toolButtons[tool] = b
            stack.addArrangedSubview(b)
        }
        stack.addArrangedSubview(Toolbar.divider())
        inkButton.onPress = { [weak self] in
            guard let self = self else {
                return
            }
            self.setTray(self.inkOpen ? nil : .ink)
        }
        stack.addArrangedSubview(inkButton)
        fadeButton.onPress = { [weak self] in
            guard let self = self else {
                return
            }
            self.setTray(self.openTray == .fade ? nil : .fade)
        }
        stack.addArrangedSubview(fadeButton)
        undoButton.onPress = { [weak self] in
            self?.onUndo?()
        }
        stack.addArrangedSubview(undoButton)
        redoButton.onPress = { [weak self] in
            self?.onRedo?()
        }
        stack.addArrangedSubview(redoButton)
        setHistory(canUndo: false, canRedo: false)
        let clear = Toolbar.makeButton(symbol: "trash", tip: "Erase all  (\(Preferences.clearShortcut.display))")
        clear.onPress = { [weak self] in
            self?.onClear?()
        }
        stack.addArrangedSubview(clear)
        stack.addArrangedSubview(Toolbar.divider())
        spotlightButton.onPress = { [weak self] in
            self?.onSpotlight?()
        }
        stack.addArrangedSubview(spotlightButton)
        // Turns the loupe on with its magnifications to pick from, and a second click turns it off.
        loupeButton.onPress = { [weak self] in
            guard let self = self else {
                return
            }
            let wasOn = self.loupeOn
            self.onLoupe?()
            self.setTray(wasOn ? nil : .loupe)
        }
        stack.addArrangedSubview(loupeButton)
        // Opens the last whiteboard with its styles to switch between, and a second click closes it.
        whiteboardButton.onPress = { [weak self] in
            guard let self = self else {
                return
            }
            if self.whiteboard == nil {
                self.onWhiteboard?(Preferences.whiteboardStyle)
                self.setTray(.whiteboard)
            } else {
                self.onWhiteboard?(nil)
                self.setTray(nil)
            }
        }
        stack.addArrangedSubview(whiteboardButton)
        keysButton.onPress = {
            Preferences.showShortcuts.toggle()
        }
        stack.addArrangedSubview(keysButton)
        cameraButton.onPress = { [weak self] in
            guard let self = self else {
                return
            }
            self.setTray(self.openTray == .screenshot ? nil : .screenshot)
        }
        stack.addArrangedSubview(cameraButton)
        let hide = Toolbar.makeButton(symbol: "chevron.down", tip: "Hide the toolbar  (\(Preferences.toolbarShortcut.display))")
        hide.onPress = { [weak self] in
            self?.onHide?()
        }
        stack.addArrangedSubview(hide)
        let exit = Toolbar.makeButton(symbol: "xmark", tip: "Exit  (Esc)")
        exit.onPress = { [weak self] in
            self?.onExit?()
        }
        stack.addArrangedSubview(exit)

        permissionButton.bezelStyle = .rounded
        permissionButton.isBordered = false
        permissionButton.wantsLayer = true
        permissionButton.layer?.cornerRadius = 10
        permissionButton.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.9).cgColor
        permissionButton.attributedTitle = NSAttributedString(string: "  Allow clicks & drawing  ", attributes: [
            .foregroundColor: NSColor.black,
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
        ])
        permissionButton.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)
        permissionButton.imagePosition = .imageLeading
        permissionButton.contentTintColor = .black
        permissionButton.toolTip = "Pointy needs Accessibility permission to intercept clicks and draw"
        permissionButton.heightAnchor.constraint(equalToConstant: 32).isActive = true
        permissionButton.onPress = { [weak self] in
            self?.onFixPermission?()
        }
        permissionButton.isHidden = true
        stack.addArrangedSubview(permissionButton)

        panel.contentView?.removeFocusRings()
        resize()
        refreshInk()
        refreshFade()
        refreshKeys()
        NotificationCenter.default.addObserver(forName: Preferences.changed, object: nil, queue: .main) { [weak self] _ in
            self?.refreshInk()
            self?.refreshFade()
            self?.refreshKeys()
        }
    }

    /// A dark glass panel at the toolbar's level on every Space, showing `row`. Interactive panels stay
    /// up when the app deactivates; the others let clicks through.
    private static func makePanel(size: CGSize, radius: CGFloat, row: NSStackView, spacing: CGFloat,
                                  insets: NSEdgeInsets, interactive: Bool) -> Panel {
        let p = Panel(contentRect: CGRect(origin: .zero, size: size),
                      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        if interactive {
            p.hidesOnDeactivate = false
            p.isFloatingPanel = true
            p.becomesKeyOnlyIfNeeded = true
        } else {
            p.ignoresMouseEvents = true
        }
        p.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        p.alphaValue = 0
        let background = NSVisualEffectView.darkGlass(radius: radius)
        p.contentView = background
        row.orientation = .horizontal
        row.spacing = spacing
        row.edgeInsets = insets
        background.addFilling(row)
        return p
    }

    /// Opening the ink tray; closing closes whichever tray is open.
    private func setInkOpen(_ open: Bool) {
        setTray(open ? .ink : nil)
    }

    private func setTray(_ kind: TrayKind?) {
        guard kind != openTray else {
            return
        }
        openTray = kind
        watchClicks(kind != nil)
        if let kind = kind {
            fillTray(kind)
            placeTray()
            tray.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                tray.animator().alphaValue = 1
            }
        } else {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.12
                tray.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                guard let self = self, self.openTray == nil else {
                    return
                }
                self.tray.orderOut(nil)
            })
        }
        refreshInk()
        refreshFade()
        refreshHand()
        cameraButton.lit = openTray == .screenshot
        refreshWhiteboard()
    }

    /// A click outside the toolbar closes its open tray.
    func closeTray(unlessAt p: CGPoint) {
        if openTray != nil && !panel.frame.contains(p) && !tray.frame.contains(p) {
            setTray(nil)
        }
    }

    /// Watches for clicks while a tray is open, in other apps and in Pointy's own windows, so a click
    /// anywhere else closes it.
    private var trayMonitors: [Any] = []

    private func watchClicks(_ on: Bool) {
        if !on {
            trayMonitors.forEach(NSEvent.removeMonitor)
            trayMonitors = []
            return
        }
        guard trayMonitors.isEmpty else {
            return
        }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            self?.closeTray(unlessAt: NSEvent.mouseLocation)
        }) {
            trayMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.closeTray(unlessAt: NSEvent.mouseLocation)
            return event
        }) {
            trayMonitors.append(local)
        }
    }

    /// Dims Undo and Redo when there's nothing to take back or do again.
    func setHistory(canUndo: Bool, canRedo: Bool) {
        undoButton.contentTintColor = NSColor(white: 1, alpha: canUndo ? 0.85 : 0.3)
        redoButton.contentTintColor = NSColor(white: 1, alpha: canRedo ? 0.85 : 0.3)
    }

    /// Shows whether the whiteboard is open on the pointer's display, and in which style.
    func setWhiteboard(_ style: WhiteboardStyle?) {
        whiteboard = style
        if style == nil && openTray == .whiteboard {
            setTray(nil)
        }
        refreshWhiteboard()
    }

    private func refreshWhiteboard() {
        whiteboardButton.lit = whiteboard != nil || openTray == .whiteboard
        for (style, b) in whiteboardButtons {
            b.lit = style == whiteboard
        }
    }

    private static let shapeTip = "Shapes: rectangle or ellipse"

    func setSpotlight(_ on: Bool) {
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        spotlightButton.image = NSImage(systemSymbolName: on ? "flashlight.on.fill" : "flashlight.off.fill",
                                        accessibilityDescription: "Spotlight")?.withSymbolConfiguration(config)
        spotlightButton.lit = on
    }

    func setLoupe(_ on: Bool) {
        loupeOn = on
        if !on && openTray == .loupe {
            setTray(nil)
        }
        loupeButton.lit = on
    }

    private func refreshKeys() {
        let on = Preferences.showShortcuts
        keysButton.lit = on
        keysButton.toolTip = on ? "Hide shortcuts on screen" : "Show shortcuts on screen"
    }

    private func refreshZoom() {
        let closest = Toolbar.zooms.min { abs($0 - Preferences.loupeMagnification) < abs($1 - Preferences.loupeMagnification) }
        for (value, b) in zoomButtons {
            b.lit = value == closest
        }
    }

    /// Hides the toolbar and its tray for a moment, so a screenshot leaves them out.
    func setHiddenForScreenshot(_ hidden: Bool) {
        if hidden {
            setTray(nil)
            hideHint()
            hideTip()
        }
        panel.alphaValue = hidden ? 0 : (revealed ? 1 : 0)
    }

    /// Puts the open tray just above the toolbar, over the button it belongs to. Called again when the
    /// tray or the toolbar changes size, so the two never overlap.
    private func placeTray() {
        guard let kind = openTray else {
            return
        }
        let anchor: NSView
        switch kind {
        case .ink: anchor = inkButton
        case .fade: anchor = fadeButton
        case .font: anchor = toolButtons[.text] ?? inkButton
        case .hands: anchor = handButton
        case .screenshot: anchor = cameraButton
        case .shape: anchor = toolButtons[.rectangle] ?? inkButton
        case .whiteboard: anchor = whiteboardButton
        case .loupe: anchor = loupeButton
        }
        panel.layoutIfNeeded()
        let r = panel.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let size = tray.frame.size
        // The hand picker is wide, so it sits over the toolbar's left end rather than past it.
        let x = kind == .hands ? max(panel.frame.minX, r.midX - size.width / 2) : r.midX - size.width / 2
        tray.setFrameOrigin(CGPoint(x: x, y: panel.frame.maxY + 8))
        tray.invalidateShadow()
    }

    private func fillTray(_ kind: TrayKind) {
        trayStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        swatches = [:]
        sizeButtons = []
        fadeButtons = []
        fontButtons = [:]
        pickerButtons = [:]
        shapeButtons = [:]
        whiteboardButtons = [:]
        zoomButtons = []
        let round = { (b: Button) in b.layer?.cornerRadius = 15 }
        switch kind {
        case .ink:
            for choice in InkChoice.allCases {
                let b = Toolbar.makeButton(tip: choice.title, side: 30)
                b.onPress = { [weak self] in
                    Preferences.inkChoice = choice
                    self?.setTray(nil)
                }
                round(b)
                swatches[choice] = b
                trayStack.addArrangedSubview(b)
            }
            trayStack.addArrangedSubview(Toolbar.divider())
            for (i, pen) in Toolbar.penSizes.enumerated() {
                let b = Toolbar.makeButton(image: Toolbar.sizeDot(i), tip: "\(pen.title) lines", side: 30)
                b.onPress = { [weak self] in
                    Preferences.penSize = pen.size
                    self?.setTray(nil)
                }
                round(b)
                sizeButtons.append((pen.size, b))
                trayStack.addArrangedSubview(b)
            }
        case .font:
            for font in TextFont.allCases {
                let b = Toolbar.makeButton(image: Toolbar.label("Aa", font: font.font(size: 15)), tip: "\(font.title) text", side: 34)
                b.onPress = { [weak self] in
                    Preferences.textFont = font
                    self?.setTray(nil)
                }
                fontButtons[font] = b
                trayStack.addArrangedSubview(b)
            }
        case .hands:
            // Every hand, eight to a row. Click one to use it.
            let grid = NSStackView()
            grid.orientation = .vertical
            grid.alignment = .leading
            grid.spacing = 4
            let all = PointerStyle.allCases
            for start in stride(from: 0, to: all.count, by: 8) {
                let row = NSStackView()
                row.orientation = .horizontal
                row.spacing = 4
                for style in all[start..<min(start + 8, all.count)] {
                    let b = Toolbar.makeButton(image: Toolbar.icon(for: style), tip: style.title, side: 56)
                    b.onPress = { [weak self] in
                        self?.onPick?(style)
                        self?.setTray(nil)
                    }
                    pickerButtons[style] = b
                    row.addArrangedSubview(b)
                }
                grid.addArrangedSubview(row)
            }
            trayStack.addArrangedSubview(grid)
        case .shape:
            for shape in [InkTool.rectangle, .ellipse] {
                let b = Toolbar.makeButton(symbol: shape.symbol, tip: shape.title, side: 34)
                b.onPress = { [weak self] in
                    Preferences.shapeTool = shape
                    self?.onTool?(shape)
                    self?.setTray(nil)
                }
                shapeButtons[shape] = b
                trayStack.addArrangedSubview(b)
            }
        case .loupe:
            for value in Toolbar.zooms {
                let title = value == value.rounded() ? "\(Int(value))×" : String(format: "%.1f×", value)
                let b = Toolbar.makeButton(image: Toolbar.label(title), tip: "Magnify \(title)", side: 34)
                b.onPress = { [weak self] in
                    Preferences.loupeMagnification = value
                    self?.setTray(nil)
                }
                zoomButtons.append((value, b))
                trayStack.addArrangedSubview(b)
            }
            refreshZoom()
        case .whiteboard:
            for style in WhiteboardStyle.allCases {
                let b = Toolbar.makeButton(image: Toolbar.boardDot(style), tip: style.title, side: 30)
                // The tray stays open, so you can try the styles; drawing or clicking elsewhere closes it.
                b.onPress = { [weak self] in
                    self?.onWhiteboard?(style)
                }
                round(b)
                whiteboardButtons[style] = b
                trayStack.addArrangedSubview(b)
            }
        case .screenshot:
            let copy = Toolbar.makeButton(symbol: "doc.on.clipboard", tip: "Copy a screenshot to the clipboard", side: 34)
            copy.onPress = { [weak self] in
                self?.setTray(nil)
                self?.onScreenshot?(false)
            }
            let save = Toolbar.makeButton(symbol: "square.and.arrow.down",
                                          tip: "Save a screenshot to \(Preferences.screenshotFolder.lastPathComponent)", side: 34)
            save.onPress = { [weak self] in
                self?.setTray(nil)
                self?.onScreenshot?(true)
            }
            trayStack.addArrangedSubview(copy)
            trayStack.addArrangedSubview(save)
        case .fade:
            for choice in Toolbar.fadeChoices {
                let b = choice.symbol.map { Toolbar.makeButton(symbol: $0, tip: choice.title, side: 34) }
                    ?? Toolbar.makeButton(image: Toolbar.label(choice.label ?? ""), tip: choice.title, side: 34)
                b.onPress = { [weak self] in
                    Preferences.fadeSeconds = choice.seconds
                    self?.setTray(nil)
                }
                fadeButtons.append((choice.seconds, b))
                trayStack.addArrangedSubview(b)
            }
        }
        tray.contentView?.removeFocusRings()
        trayStack.layoutSubtreeIfNeeded()
        tray.setContentSize(trayStack.fittingSize)
    }

    private func refreshFade() {
        let current = Preferences.fadeSeconds
        let choice = Toolbar.fadeChoices.first { $0.seconds == current }
        let symbol: String
        switch Preferences.fade {
        case .keep: symbol = "infinity"
        case .trail: symbol = "point.topleft.down.to.point.bottomright.curvepath"
        case .after: symbol = "timer"
        }
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        let tip = "Lines: \((choice?.title ?? "fade").lowercased())"
        fadeButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?.withSymbolConfiguration(config)
        fadeButton.toolTip = tip
        fadeButton.lit = openTray == .fade
        for (seconds, b) in fadeButtons {
            b.lit = seconds == current
        }
    }

    private func refreshInk() {
        let style = current ?? PointerStyle.saved
        inkButton.image = Preferences.inkChoice == .rainbow
            ? Toolbar.rainbowDot() : Toolbar.inkDot(Preferences.inkChoice.resolved(for: style))
        inkButton.lit = inkOpen
        let hidden = !Preferences.showInkButton
        if inkButton.isHidden != hidden {
            inkButton.isHidden = hidden
            if hidden {
                setInkOpen(false)
            }
            resizeKeepingCenter()
        }
        for (choice, b) in swatches {
            b.image = choice.color.map(Toolbar.inkDot) ?? Toolbar.rainbowDot()
            b.lit = choice == Preferences.inkChoice
        }
        for (font, b) in fontButtons {
            b.lit = font == Preferences.textFont
        }
        let closest = Toolbar.penSizes.min { abs($0.size - Preferences.penSize) < abs($1.size - Preferences.penSize) }?.size
        for (size, b) in sizeButtons {
            b.lit = size == closest
        }
    }

    private var barFrame: CGRect { panel.frame }

    private func resizeKeepingCenter() {
        let base = barFrame
        let size = fittingBarSize()
        setBarFrame(CGRect(x: (base.midX - size.width / 2).rounded(), y: base.minY, width: size.width, height: size.height))
    }

    private func setBarFrame(_ frame: CGRect) {
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
    }

    private func fittingBarSize() -> CGSize {
        stack.layoutSubtreeIfNeeded()
        return stack.fittingSize
    }

    /// Shows the hand in use on the toolbar's hand button.
    private func refreshHand() {
        guard let style = current else {
            return
        }
        handButton.image = Toolbar.icon(for: style)
        handButton.toolTip = "\(style.title). Click for all hands"
        handButton.lit = openTray == .hands
        for (s, b) in pickerButtons {
            b.lit = s == style
        }
    }

    private func toggleHands() {
        setTray(openTray == .hands ? nil : .hands)
    }

    /// Shows whether clicks go through to apps (the cursor is lit) or tap and draw (the tool is lit).
    func setLocked(_ locked: Bool) {
        clicksThrough = !locked
        cursorButton.toolTip = clicksThrough
            ? "Clicks go to your apps. Pick a tool to draw  (⇧⇧)"
            : "Use your apps: clicks go through  (⇧⇧)"
        refreshTools()
    }

    private func refreshTools() {
        cursorButton.lit = clicksThrough
        for (t, b) in toolButtons {
            b.lit = !clicksThrough && (t == currentTool || (t == .rectangle && currentTool == .ellipse))
        }
        for (t, b) in shapeButtons {
            b.lit = t == currentTool
        }
    }

    enum Part {
        case bar, inkTray, fadeTray, handsTray, shapeTray, whiteboardTray, hint, tip, tipAfter(Int)
    }

    /// Renders one part on a dark backdrop, for --toolbar-test.
    func snapshot(_ part: Part) -> NSBitmapImageRep? {
        let window: NSWindow?
        switch part {
        case .bar:
            window = panel
        case .inkTray:
            setTray(.ink)
            window = tray
        case .fadeTray:
            setTray(.fade)
            window = tray
        case .handsTray:
            setTray(.hands)
            window = tray
        case .shapeTray:
            setTray(.shape)
            window = tray
        case .whiteboardTray:
            setTray(.whiteboard)
            window = tray
        case .hint:
            window = hint
        case .tip:
            showTip(keysButton.tip ?? "", over: keysButton)
            window = tipPanel
        case .tipAfter(let which):
            // Tips shown one after another, as when moving along the bar.
            for b in [whiteboardButton, keysButton, loupeButton, undoButton].prefix(which + 1) {
                showTip(b.tip ?? "", over: b)
            }
            window = tipPanel
        }
        guard let view = window?.contentView else {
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

    private func scheduleTip(for button: Button) {
        tipShow?.cancel()
        guard let tip = button.tip, !tip.isEmpty else {
            hideTip()
            return
        }
        let show = DispatchWorkItem { [weak self, weak button] in
            guard let self = self, let button = button, button.window?.isVisible == true else {
                return
            }
            self.showTip(tip, over: button)
        }
        tipShow = show
        DispatchQueue.main.asyncAfter(deadline: .now() + (Date() < tipWarmUntil ? 0 : 0.45), execute: show)
    }

    /// Shows `tip` centred above `button`, and above the open tray when that is in the way. A shortcut at
    /// the end, written "Undo  (⌘Z)", is set apart in a dimmer colour.
    private func showTip(_ tip: String, over button: Button) {
        tipRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        var title = tip
        var keys: String?
        if let open = tip.range(of: "  ("), tip.hasSuffix(")") {
            title = String(tip[..<open.lowerBound])
            keys = String(tip[open.upperBound..<tip.index(before: tip.endIndex)])
        }
        let text = NSMutableAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
            .foregroundColor: NSColor.white,
        ])
        if let keys = keys {
            text.append(NSAttributedString(string: "  " + keys, attributes: [
                .font: NSFont.systemFont(ofSize: 12.5, weight: .semibold),
                .foregroundColor: NSColor(white: 1, alpha: 0.55),
            ]))
        }
        // Sized from the text alone and always one line, so a tooltip never keeps the shape of the one before.
        let label = NSTextField(labelWithAttributedString: text)
        label.maximumNumberOfLines = 1
        label.cell?.wraps = false
        tipPanel.setContentSize(CGSize(width: ceil(label.intrinsicContentSize.width) + 20, height: Toolbar.tipHeight))
        tipRow.addArrangedSubview(label)
        guard let window = button.window else {
            return
        }
        let r = window.convertToScreen(button.convert(button.bounds, to: nil))
        var top = window.frame.maxY
        if window === panel, openTray != nil, tray.frame.minX < r.maxX, tray.frame.maxX > r.minX {
            top = tray.frame.maxY
        }
        let size = tipPanel.frame.size
        var x = (r.midX - size.width / 2).rounded()
        if let screen = window.screen?.visibleFrame {
            x = min(max(x, screen.minX + 8), screen.maxX - size.width - 8)
        }
        tipPanel.setFrameOrigin(CGPoint(x: x, y: top + 8))
        tipPanel.invalidateShadow()
        tipPanel.orderFrontRegardless()
        tipPanel.alphaValue = 1
        tipWarmUntil = .distantFuture
    }

    private static let tipHeight: CGFloat = 28

    private func hideTip() {
        tipShow?.cancel()
        tipShow = nil
        if tipPanel.alphaValue > 0 {
            // Moving straight on to the next button shows its tooltip without the pause.
            tipWarmUntil = Date().addingTimeInterval(0.4)
        }
        tipPanel.alphaValue = 0
        tipPanel.orderOut(nil)
    }

    /// Shows the hint row above the toolbar, and hides it after `seconds` unless another hint replaces it first.
    func showHint(_ parts: [(key: String, text: String)], for seconds: TimeInterval) {
        hideHint()
        let row = NSStackView()
        let p = Toolbar.makePanel(size: CGSize(width: 300, height: 36), radius: 12, row: row, spacing: 14,
                                  insets: NSEdgeInsets(top: 9, left: 16, bottom: 9, right: 16), interactive: false)
        for part in parts {
            let text = NSMutableAttributedString(string: part.key, attributes: [
                .font: NSFont.systemFont(ofSize: 12.5, weight: .semibold),
                .foregroundColor: NSColor.white,
            ])
            text.append(NSAttributedString(string: " " + part.text, attributes: [
                .font: NSFont.systemFont(ofSize: 12.5),
                .foregroundColor: NSColor(white: 1, alpha: 0.7),
            ]))
            row.addArrangedSubview(NSTextField(labelWithAttributedString: text))
        }
        row.layoutSubtreeIfNeeded()
        p.setContentSize(row.fittingSize)
        p.setFrameOrigin(CGPoint(x: panel.frame.midX - p.frame.width / 2, y: panel.frame.maxY + 12))
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.2
            p.animator().alphaValue = 1
        }
        hint = p
        let hide = DispatchWorkItem { [weak self] in
            self?.hideHint()
        }
        hintHide = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: hide)
    }

    func hideHint() {
        hintHide?.cancel()
        hintHide = nil
        guard let p = hint else {
            return
        }
        hint = nil
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.3
            p.animator().alphaValue = 0
        }, completionHandler: {
            p.orderOut(nil)
        })
    }

    func select(_ style: PointerStyle) {
        current = style
        refreshHand()
        refreshInk()
    }

    func select(_ tool: InkTool) {
        currentTool = tool
        if tool == .rectangle || tool == .ellipse, let b = toolButtons[.rectangle] {
            let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
            b.image = NSImage(systemSymbolName: tool.symbol, accessibilityDescription: Toolbar.shapeTip)?.withSymbolConfiguration(config)
        }
        refreshTools()
    }

    func setNeedsPermission(_ needed: Bool) {
        guard permissionButton.isHidden == needed else {
            return
        }
        permissionButton.isHidden = !needed
        resizeKeepingCenter()
    }

    func place(on screen: NSScreen) {
        setInkOpen(false)
        let f = barFrame
        setBarFrame(CGRect(x: screen.frame.midX - f.width / 2, y: screen.visibleFrame.minY + 14, width: f.width, height: f.height))
    }

    func rejoinAllSpaces() {
        panel.rejoinAllSpaces()
        tray.rejoinAllSpaces()
        tipPanel.rejoinAllSpaces()
    }

    func show() {
        panel.orderFrontRegardless()
        panel.invalidateShadow()
    }

    func hide() {
        setInkOpen(false)
        hideHint()
        hideTip()
        revealed = false
        panel.alphaValue = 0
        panel.orderOut(nil)
    }

    func setRevealed(_ value: Bool) {
        guard value != revealed else {
            return
        }
        revealed = value
        if !value {
            setInkOpen(false)
            hideTip()
        }
        panel.ignoresMouseEvents = !value
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = value ? 0.15 : 0.35
            panel.animator().alphaValue = value ? 1 : 0
        }
    }

    private func resize() {
        let size = fittingBarSize()
        let f = barFrame
        setBarFrame(CGRect(x: f.minX, y: f.minY, width: size.width, height: size.height))
    }

    private static func makeButton(image: NSImage? = nil, symbol: String? = nil, tip: String, side: CGFloat = 40) -> Button {
        let b = Button()
        b.isBordered = false
        b.bezelStyle = .regularSquare
        b.imageScaling = .scaleProportionallyUpOrDown
        b.toolTip = tip
        b.setAccessibilityLabel(tip)
        b.wantsLayer = true
        b.layer?.cornerRadius = 10
        if let image = image {
            b.image = image
        }
        if let symbol = symbol {
            let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
            b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?.withSymbolConfiguration(config)
            b.contentTintColor = NSColor(white: 1, alpha: 0.85)
            b.imageScaling = .scaleNone
        }
        b.widthAnchor.constraint(equalToConstant: side).isActive = true
        b.heightAnchor.constraint(equalToConstant: side).isActive = true
        return b
    }

    /// A dot with a soft drop shadow; `fill` paints the dot itself, given its centre and radius.
    private static func dot(_ fill: @escaping (CGPoint, CGFloat) -> Void) -> NSImage {
        NSImage(size: NSSize(width: 64, height: 64), flipped: false) { rect in
            let c = CGPoint(x: rect.midX, y: rect.midY)
            let r: CGFloat = 13
            NSColor(white: 0, alpha: 0.35).setFill()
            NSBezierPath(ovalIn: CGRect(x: c.x - r - 1.5, y: c.y - r - 2.5, width: 2 * r + 3, height: 2 * r + 3)).fill()
            fill(c, r)
            return true
        }
    }

    private static func inkDot(_ color: CGColor) -> NSImage {
        dot { c, r in
            (NSColor(cgColor: color) ?? .white).setFill()
            NSBezierPath(ovalIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)).fill()
            NSColor(white: 1, alpha: 0.35).setFill()
            NSBezierPath(ovalIn: CGRect(x: c.x - r * 0.55, y: c.y + r * 0.15, width: r * 0.7, height: r * 0.5)).fill()
        }
    }

    /// Short white text, such as "3s", drawn as a button image.
    private static func label(_ text: String, font: NSFont = .systemFont(ofSize: 12.5, weight: .semibold)) -> NSImage {
        NSImage(size: NSSize(width: 34, height: 34), flipped: false) { rect in
            let s = NSAttributedString(string: text, attributes: [
                .font: font,
                .foregroundColor: NSColor(white: 1, alpha: 0.85),
            ])
            let size = s.size()
            s.draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
            return true
        }
    }

    /// The whiteboard's colour as a dot: white, black, or frosted glass.
    private static func boardDot(_ style: WhiteboardStyle) -> NSImage {
        dot { c, r in
            let oval = NSBezierPath(ovalIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            switch style {
            case .white:
                NSColor.white.setFill()
                oval.fill()
            case .black:
                NSColor(white: 0.07, alpha: 1).setFill()
                oval.fill()
                NSColor(white: 1, alpha: 0.35).setStroke()
                oval.lineWidth = 1.5
                oval.stroke()
            case .glass:
                let glass = NSGradient(colors: [NSColor(white: 1, alpha: 0.75), NSColor(white: 1, alpha: 0.2)])
                glass?.draw(in: oval, angle: -60)
                NSColor(white: 1, alpha: 0.6).setStroke()
                oval.lineWidth = 1.5
                oval.stroke()
            }
        }
    }

    /// A white dot that grows with the pen size, for the ink tray.
    private static func sizeDot(_ index: Int) -> NSImage {
        NSImage(size: NSSize(width: 64, height: 64), flipped: false) { rect in
            let r: CGFloat = [4, 7, 11][min(index, 2)]
            NSColor(white: 1, alpha: 0.9).setFill()
            NSBezierPath(ovalIn: CGRect(x: rect.midX - r, y: rect.midY - r, width: 2 * r, height: 2 * r)).fill()
            return true
        }
    }

    /// A colour wheel that runs smoothly through the hues, softened towards a white centre.
    private static func rainbowDot() -> NSImage {
        dot { c, r in
            let slices = 180
            for i in 0..<slices {
                let path = NSBezierPath()
                path.move(to: c)
                // Each slice overlaps the next a little, so no seams show between them.
                let a0 = CGFloat(i) * 360 / CGFloat(slices) + 90
                path.appendArc(withCenter: c, radius: r, startAngle: a0, endAngle: a0 + 360 / CGFloat(slices) + 0.8)
                path.close()
                NSColor(hue: CGFloat(i) / CGFloat(slices), saturation: 0.78, brightness: 0.98, alpha: 1).setFill()
                path.fill()
            }
            let glow = NSGradient(colors: [NSColor(white: 1, alpha: 0.85), NSColor(white: 1, alpha: 0)])
            glow?.draw(in: NSBezierPath(ovalIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)),
                       relativeCenterPosition: .zero)
        }
    }

    private static func divider() -> NSView {
        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor(white: 1, alpha: 0.18).cgColor
        v.widthAnchor.constraint(equalToConstant: 1).isActive = true
        v.heightAnchor.constraint(equalToConstant: 24).isActive = true
        return v
    }

    static func icon(for style: PointerStyle) -> NSImage? {
        style.assetName.flatMap(HandAsset.thumbnail)
    }
}
