import AppKit

final class ArmView: NSView {
    private let group = CALayer()
    private let rodLayer = CALayer()
    private let handLayer = CALayer()

    private(set) var style: PointerStyle = .lavender
    private var asset: HandAsset?

    private var handLenFrac: CGFloat = Preferences.pointerSize
    private var showShadow = Preferences.showShadow
    private let minRodFrac: CGFloat = 0.05
    private let gripLeanFrac: CGFloat = 0.30
    private let gripDepthFrac: CGFloat = 0.12
    private let gripFollow: CGFloat = 0.08
    private let liftFrac: CGFloat = 0.06

    /// The drawing on the display the pointer is on. Each display has its own (see Board).
    private(set) var ink = Ink()
    let loupe = Loupe()
    var held = false
    var inkWidth: CGFloat { max(2, max(3, bounds.height * 0.0055) * Preferences.penSize) }

    private var pressAmount: CGFloat = 0
    private var gripX: CGFloat?
    private var lastPose: [CGFloat] = []
    private var gripTarget: CGFloat?
    private var lastCursor: CGPoint?
    private var displayImageHeight = 0

    var isSettling: Bool {
        if pressAmount > 0.002 || swingStart != nil {
            return true
        }
        guard let gx = gripX, let target = gripTarget else {
            return false
        }
        return abs(target - gx) > 0.5
    }

    var pointerHidden = false {
        didSet {
            updateVisibility()
            loupe.suppressed = pointerHidden
        }
    }

    /// Fades the hand (not the ink) out while the mouse rests, and quickly back in when it moves.
    private(set) var resting = false

    func setResting(_ value: Bool) {
        guard value != resting else {
            return
        }
        resting = value
        for l in [group] {
            let anim = CABasicAnimation(keyPath: "opacity")
            anim.fromValue = l.presentation()?.opacity ?? l.opacity
            anim.toValue = value ? 0 : 1
            anim.duration = value ? 0.6 : 0.15
            anim.timingFunction = CAMediaTimingFunction(name: value ? .easeIn : .easeOut)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            l.opacity = value ? 0 : 1
            CATransaction.commit()
            l.add(anim, forKey: "rest")
        }
    }

    private func updateVisibility() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        group.isHidden = pointerHidden
        CATransaction.commit()
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let root = CALayer()
        root.masksToBounds = false
        layer = root
        wantsLayer = true
        root.addSublayer(ink.layer)
        root.addSublayer(spotlight)
        root.addSublayer(loupe.layer)
        root.addSublayer(ripples)
        root.addSublayer(group)
        setUpSpotlight()

        root.addSublayer(badge)
        badge.bounds = CGRect(x: 0, y: 0, width: 26, height: 26)
        badge.cornerRadius = 13
        badge.backgroundColor = NSColor(white: 0.1, alpha: 0.85).cgColor
        badge.borderColor = NSColor(white: 1, alpha: 0.25).cgColor
        badge.borderWidth = 1
        badge.contentsGravity = .center
        badge.contentsScale = 2
        badge.isHidden = true

        group.masksToBounds = false
        group.addSublayer(rodLayer)
        group.addSublayer(handLayer)
        for sub in [rodLayer, handLayer] {
            sub.contentsGravity = .resize
            sub.contentsScale = 2
            sub.anchorPoint = CGPoint(x: 0.5, y: 0)
            sub.shadowColor = NSColor.black.cgColor
        }


        setStyle(PointerStyle.saved)
        // The pointer timer may be asleep while the mouse is still, so redraw at the last cursor position.
        NotificationCenter.default.addObserver(forName: Preferences.changed, object: nil, queue: .main) { [weak self] _ in
            guard let self = self,
                  self.handLenFrac != Preferences.pointerSize || self.showShadow != Preferences.showShadow else {
                return
            }
            self.handLenFrac = Preferences.pointerSize
            self.showShadow = Preferences.showShadow
            if let cursor = self.lastCursor {
                self.aim(cursor: cursor)
            }
        }
    }

    /// Draws with `newInk` from now on, carrying the tool and colour over. The old ink's layer is
    /// taken out, for its display's board to keep.
    func setInk(_ newInk: Ink) {
        guard newInk !== ink else {
            return
        }
        newInk.tool = ink.tool
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ink.layer.removeFromSuperlayer()
        layer?.insertSublayer(newInk.layer, at: 0)
        CATransaction.commit()
        ink = newInk
        updateInkColor()
        applyBackingScale()
    }

    func updateInkColor() {
        ink.color = Preferences.inkChoice.resolved(for: style)
        ink.rainbow = Preferences.inkChoice == .rainbow
    }

    func setStyle(_ newStyle: PointerStyle) {
        style = newStyle
        asset = newStyle.assetName.flatMap(HandAsset.load)
        if asset == nil {
            // A hand that can't be loaded, such as a custom one that was deleted, falls back to the default.
            style = .lavender
            asset = PointerStyle.lavender.assetName.flatMap(HandAsset.load)
        }
        updateInkColor()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let a = asset {
            group.anchorPoint = CGPoint(x: a.rodX, y: 0)
            displayImageHeight = 0
            updateDisplayImage(a)
            rodLayer.contentsRect = CGRect(x: 0, y: 1 - a.rodEnd, width: 1, height: a.rodEnd - a.wrist)
            handLayer.contentsRect = CGRect(x: 0, y: 1 - a.wrist, width: 1, height: a.wrist - a.handTop)
        }
        CATransaction.commit()
        updateVisibility()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not used")
    }

    func press() {
        swingStart = nil
        pressAmount = 1
        runLanded()
    }

    // MARK: Swing tap

    /// When the swing started: the stick lifts, then swings down onto the spot and presses.
    private var swingStart: CFTimeInterval?
    private static let swingUp: CFTimeInterval = 0.12
    private static let swingDown: CFTimeInterval = 0.09

    private var swings: Bool { Preferences.swingHeight > 0 }

    /// The button went down. Without the swing the hand presses at once. With it, the hand waits:
    /// a drag presses when it starts, and a tap swings when the button comes up.
    func buttonDown() {
        if !swings {
            press()
        }
    }

    /// A tap finished: the stick lifts and swings down onto the spot, if that's turned on.
    func swingTap() {
        if swings {
            swingStart = CACurrentMediaTime()
        }
    }

    /// Runs `action` when the fingertip lands: now, or at the end of the swing, so a tap's sound and
    /// ring come as the hand touches down.
    func afterLanding(_ action: @escaping () -> Void) {
        if swingStart == nil {
            action()
        } else {
            landed.append(action)
        }
    }

    private var landed: [() -> Void] = []

    private func runLanded() {
        let actions = landed
        landed = []
        actions.forEach { $0() }
    }

    /// How far the swing has lifted the fingertip right now, landing it when it's done.
    private func swingOffset(_ screenH: CGFloat) -> CGPoint {
        guard let start = swingStart else {
            return .zero
        }
        let t = CACurrentMediaTime() - start
        let k: CGFloat
        if t < ArmView.swingUp {
            let u = CGFloat(t / ArmView.swingUp)
            k = 1 - (1 - u) * (1 - u)
        } else if t < ArmView.swingUp + ArmView.swingDown {
            let u = CGFloat((t - ArmView.swingUp) / ArmView.swingDown)
            k = 1 - u * u
        } else {
            swingStart = nil
            pressAmount = 1
            k = 0
            DispatchQueue.main.async { [weak self] in self?.runLanded() }
        }
        let h = CGFloat(Preferences.swingHeight)
        return CGPoint(x: k * h * 0.025 * screenH, y: k * h * 0.09 * screenH)
    }

    // MARK: Tap ring

    private let ripples = CALayer()

    /// A ring that spreads out from where a tap landed and fades.
    func ripple(at p: CGPoint, color: CGColor) {
        let r = max(22, bounds.height * 0.022)
        let ring = CAShapeLayer()
        ring.path = CGPath(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r), transform: nil)
        ring.fillColor = nil
        ring.strokeColor = color
        ring.lineWidth = 3
        ring.shadowColor = NSColor.black.cgColor
        ring.shadowOpacity = 0.3
        ring.shadowRadius = 2
        ring.shadowOffset = .zero
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.position = p
        ring.opacity = 0
        ripples.addSublayer(ring)
        CATransaction.commit()
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.25
        grow.toValue = 1
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.95
        fade.toValue = 0
        let thin = CABasicAnimation(keyPath: "lineWidth")
        thin.fromValue = 4
        thin.toValue = 1
        let group = CAAnimationGroup()
        group.animations = [grow, fade, thin]
        group.duration = 0.45
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ring.add(group, forKey: "ripple")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak ring] in
            ring?.removeFromSuperlayer()
        }
    }

    // MARK: Spotlight

    /// Dims the screen except for a soft circle around the pointer.
    private let spotlight = CALayer()
    private let spotMask = CALayer()
    private let spotOutside = CAShapeLayer()
    private let spotHole = CAGradientLayer()

    var spotlightOn = false {
        didSet {
            guard spotlightOn != oldValue else {
                return
            }
            let anim = CABasicAnimation(keyPath: "opacity")
            anim.fromValue = spotlight.presentation()?.opacity ?? spotlight.opacity
            anim.toValue = spotlightOn ? 1 : 0
            anim.duration = 0.25
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            spotlight.opacity = spotlightOn ? 1 : 0
            CATransaction.commit()
            spotlight.add(anim, forKey: "spot")
            if let cursor = lastCursor {
                placeSpotlight(cursor)
            }
        }
    }

    private func setUpSpotlight() {
        spotlight.backgroundColor = NSColor(white: 0, alpha: 0.6).cgColor
        spotlight.opacity = 0
        spotlight.mask = spotMask
        spotOutside.fillRule = .evenOdd
        spotOutside.fillColor = NSColor.black.cgColor
        spotHole.type = .radial
        spotHole.startPoint = CGPoint(x: 0.5, y: 0.5)
        spotHole.endPoint = CGPoint(x: 1, y: 1)
        spotMask.addSublayer(spotOutside)
        spotMask.addSublayer(spotHole)
    }

    private func placeSpotlight(_ cursor: CGPoint) {
        guard spotlightOn || spotlight.opacity > 0 else {
            return
        }
        let r = bounds.height * 0.17
        let feather = r * 0.35
        let outer = r + feather
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if spotlight.frame != bounds {
            spotlight.frame = bounds
            spotMask.frame = bounds
            spotOutside.frame = bounds
        }
        let path = CGMutablePath()
        path.addRect(bounds.insetBy(dx: -10, dy: -10))
        path.addEllipse(in: CGRect(x: cursor.x - outer, y: cursor.y - outer, width: 2 * outer, height: 2 * outer))
        spotOutside.path = path
        spotHole.frame = CGRect(x: cursor.x - outer, y: cursor.y - outer, width: 2 * outer, height: 2 * outer)
        spotHole.colors = [NSColor.clear.cgColor, NSColor.clear.cgColor, NSColor.black.cgColor]
        spotHole.locations = [0, NSNumber(value: Double(r / outer)), 1]
        CATransaction.commit()
    }

    /// A small round badge in front of the fingertip with the drawing tool's icon, so you can see what a
    /// click will do. Nil hides it.
    private let badge = CALayer()
    private var badgeSymbol: String?

    func setToolBadge(_ symbol: String?) {
        guard symbol != badgeSymbol else {
            return
        }
        badgeSymbol = symbol
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let symbol = symbol {
            let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
                .applying(.init(paletteColors: [.white]))
            badge.contents = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        }
        badge.isHidden = symbol == nil
        CATransaction.commit()
    }

    func aim(cursor realCursor: CGPoint) {
        lastCursor = realCursor
        placeSpotlight(realCursor)
        loupe.place(cursor: realCursor, in: bounds, drawing: ink.isDrawing)
        let swing = swingOffset(bounds.height)
        let cursor = CGPoint(x: realCursor.x + swing.x, y: realCursor.y + swing.y)
        if !badge.isHidden {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            // In front of the fingertip, up and to the left, clear of the fingers.
            badge.position = CGPoint(x: realCursor.x - 22, y: realCursor.y + 22)
            CATransaction.commit()
        }
        let screenH = bounds.height
        let targetX = min(max(cursor.x + gripLeanFrac * bounds.width, bounds.width * 0.15), bounds.width * 1.05)
        let gx = gripX.map { $0 + (targetX - $0) * gripFollow } ?? targetX
        gripX = gx
        gripTarget = targetX
        let grip = CGPoint(x: gx, y: -gripDepthFrac * screenH)

        if !held {
            pressAmount += (0 - pressAmount) * 0.18
        }

        guard let a = asset else {
            return
        }
        updateDisplayImage(a)

        let dx = cursor.x - grip.x
        let dy = cursor.y - grip.y
        let reach = hypot(dx, dy)
        let aimAngle = atan2(dy, dx)

        let handPts = handLenFrac * screenH * (1 - 0.06 * pressAmount)
        let s = handPts / (a.wrist - a.handTop)
        let widthPts = s * a.aspect
        let handTipPts = (a.wrist - a.tip) * s
        let tipOffX = (a.tipX - a.rodX) * widthPts

        let along = sqrt(max(0, reach * reach - tipOffX * tipOffX))
        var rodLen = along - handTipPts
        rodLen = max(minRodFrac * screenH, rodLen)
        let tipAngle = atan2(rodLen + handTipPts, tipOffX)
        let rotation = aimAngle - tipAngle

        let lift = currentLift(screenH)
        let sx = lift * 0.6
        let sy = -lift
        let shadowOffset = CGSize(
            width: sx * cos(-rotation) - sy * sin(-rotation),
            height: sx * sin(-rotation) + sy * cos(-rotation)
        )

        let pose = [rotation, rodLen, handPts, widthPts, grip.x, lift, pressAmount, showShadow ? 1 : 0, a.aspect]
            .map { ($0 * 100).rounded() }
        guard pose != lastPose else {
            return
        }
        lastPose = pose

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        for sub in [rodLayer, handLayer] {
            sub.shadowOffset = shadowOffset
            sub.shadowRadius = max(1, lift * 0.35) + 5 * pressAmount
            sub.shadowOpacity = showShadow ? Float(0.26 + 0.02 * pressAmount) : 0
        }

        rodLayer.bounds = CGRect(x: 0, y: 0, width: widthPts, height: rodLen)
        rodLayer.position = CGPoint(x: widthPts / 2, y: 0)
        handLayer.bounds = CGRect(x: 0, y: 0, width: widthPts, height: handPts)
        handLayer.position = CGPoint(x: widthPts / 2, y: rodLen)

        group.bounds = CGRect(x: 0, y: 0, width: widthPts, height: rodLen + handPts)
        group.position = grip
        group.transform = CATransform3DMakeRotation(rotation, 0, 0, 1)

        CATransaction.commit()
    }

    private func currentLift(_ screenH: CGFloat) -> CGFloat {
        liftFrac * screenH * (1 - 0.8 * pressAmount)
    }

    private func updateDisplayImage(_ a: HandAsset) {
        let full = a.image
        let scale = window?.backingScaleFactor ?? 2
        let restPts = handLenFrac * bounds.height / (a.wrist - a.handTop)
        let step = 64
        let needed = (Int((restPts * scale).rounded(.up)) + step - 1) / step * step
        let height = needed >= full.height * 9 / 10 ? full.height : max(step, needed)
        guard height != displayImageHeight else {
            return
        }
        displayImageHeight = height
        let image = height == full.height ? full : HandAsset.resized(full, height: height) ?? full
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rodLayer.contents = image
        handLayer.contents = image
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        applyBackingScale()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        applyBackingScale()
    }

    private func applyBackingScale() {
        let scale = window?.backingScaleFactor ?? 2
        rodLayer.contentsScale = scale
        handLayer.contentsScale = scale
        ink.scale = scale
    }
}
