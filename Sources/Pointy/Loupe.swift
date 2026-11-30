import AppKit
import CoreImage.CIFilterBuiltins
import CoreMedia
import ScreenCaptureKit

/// A round glass lens at the fingertip that magnifies the screen under it, live, so it works while
/// presenting and screen sharing. ScreenCaptureKit streams the display the pointer is on, leaving out
/// Pointy's own windows so the lens never shows itself. The part under the pointer is enlarged with
/// Lanczos scaling and a light sharpen, since a plain stretch of a 1x screen turns text to mush, and
/// redrawn when a new frame arrives or the pointer moves.
final class Loupe: NSObject {
    static let magnificationRange: ClosedRange<CGFloat> = 1.5...4

    let layer = CALayer()
    /// Called on the main thread when capture can't start or stops on its own, for example when
    /// Screen Recording is turned off. The loupe is off by then.
    var onFailure: (() -> Void)?

    private(set) var isOn = false
    private(set) var magnification = Loupe.clamped(Preferences.loupeMagnification)

    /// Hidden while the hand is, such as over a menu.
    var suppressed = false {
        didSet {
            if suppressed != oldValue {
                updateVisibility()
            }
        }
    }

    private let lens = CALayer()
    /// The magnified picture, one magnification across the whole lens. The glass look comes from the
    /// shading and rim on top; magnifying the edge less than the middle shows the same text twice.
    private let picture = CALayer()
    private let imaging = CIContext(options: [.cacheIntermediates: false])
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    /// The latest captured frame.
    private var frame: IOSurfaceRef?
    /// Pictures drawn for the lens, taken in turn, so the one on screen is never drawn over.
    private var outputs: [IOSurfaceRef] = []
    private var nextOutput = 0
    /// What the picture on screen shows, so an unchanged frame and pointer aren't drawn again.
    private var drawn: (frame: IOSurfaceRef, centre: CGPoint, magnification: CGFloat)?
    private let shade = CAGradientLayer()
    private let sheen = CAGradientLayer()
    private let outline = CAShapeLayer()
    private let rim = CAShapeLayer()
    private let glint = CAShapeLayer()
    private let label = CATextLayer()

    private var radius: CGFloat = 0
    /// The lens radius as a fraction of the screen height. Read once per settings change, not per frame.
    private var sizeFrac = Loupe.sizeFrac
    private var lastCursor: CGPoint?
    private var lastBounds = CGRect.zero
    private var drawing = false
    private var hasFrame = false
    private var shown = false

    private var stream: SCStream?
    private var sink: FrameSink?
    private var displayID: CGDirectDisplayID?
    /// The size in pixels the stream captures at, so a change of resolution restarts it.
    private var capturedPixels = CGSize.zero
    /// Counts capture starts, so frames and errors from a stream that has since stopped are ignored.
    private var generation = 0
    private let queue = DispatchQueue(label: "Pointy loupe frames", qos: .userInteractive)
    private var saveMagnification: DispatchWorkItem?
    private var labelFade: DispatchWorkItem?

    override init() {
        super.init()
        layer.opacity = 0
        layer.isHidden = true
        layer.shadowColor = NSColor.black.cgColor
        layer.shadowOpacity = 0.35
        layer.shadowRadius = 12
        layer.shadowOffset = CGSize(width: 0, height: -5)

        lens.masksToBounds = true
        lens.backgroundColor = NSColor(white: 0.12, alpha: 1).cgColor
        layer.addSublayer(lens)
        picture.contentsGravity = .resize
        lens.addSublayer(picture)

        // Darker towards the edge, as light leaves the glass at a slant there.
        shade.type = .radial
        shade.startPoint = CGPoint(x: 0.5, y: 0.5)
        shade.endPoint = CGPoint(x: 1, y: 1)
        shade.colors = [0, 0, 0.1, 0.38].map { NSColor(white: 0, alpha: $0).cgColor }
        shade.locations = [0, 0.66, 0.86, 1]
        lens.addSublayer(shade)

        // A faint wash of light from the top left, over the whole lens.
        sheen.startPoint = CGPoint(x: 0.15, y: 0.95)
        sheen.endPoint = CGPoint(x: 0.55, y: 0.45)
        sheen.colors = [NSColor(white: 1, alpha: 0.2).cgColor, NSColor(white: 1, alpha: 0).cgColor]
        lens.addSublayer(sheen)

        outline.fillColor = nil
        outline.strokeColor = NSColor(white: 0, alpha: 0.35).cgColor
        outline.lineWidth = 1
        layer.addSublayer(outline)
        rim.fillColor = nil
        rim.strokeColor = NSColor(white: 1, alpha: 0.6).cgColor
        rim.lineWidth = 1.5
        layer.addSublayer(rim)
        glint.fillColor = nil
        glint.strokeColor = NSColor(white: 1, alpha: 0.75).cgColor
        glint.lineCap = .round
        layer.addSublayer(glint)

        label.alignmentMode = .center
        label.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        label.fontSize = 13
        label.foregroundColor = NSColor.white.cgColor
        label.backgroundColor = NSColor(white: 0.1, alpha: 0.7).cgColor
        label.cornerRadius = 10
        label.contentsScale = 2
        label.opacity = 0
        layer.addSublayer(label)

        NotificationCenter.default.addObserver(forName: Preferences.changed, object: nil, queue: .main) { [weak self] _ in
            self?.preferencesChanged()
        }
    }

    // MARK: Turning on and off

    /// Turns the lens on over `screen`, or off. The lens appears with the first captured frame.
    func setOn(_ on: Bool, screen: NSScreen?) {
        guard on != isOn else {
            return
        }
        isOn = on
        if on, let screen = screen {
            startCapture(on: screen)
        } else {
            isOn = false
            stopCapture()
        }
        updateVisibility()
    }

    /// Moves the capture to the display the pointer moved to, or restarts it when the display's
    /// resolution changed.
    func follow(_ screen: NSScreen) {
        guard isOn, Loupe.displayID(of: screen) != displayID || Loupe.pixels(of: screen) != capturedPixels else {
            return
        }
        stopCapture()
        startCapture(on: screen)
        updateVisibility()
    }

    private static func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    /// The screen at its full backing resolution, so the lens is sharp on Retina displays.
    private static func pixels(of screen: NSScreen) -> CGSize {
        CGSize(width: (screen.frame.width * screen.backingScaleFactor).rounded(),
               height: (screen.frame.height * screen.backingScaleFactor).rounded())
    }

    private func startCapture(on screen: NSScreen) {
        guard let id = Loupe.displayID(of: screen) else {
            fail("no display number for \(screen.localizedName)")
            return
        }
        displayID = id
        let pixels = Loupe.pixels(of: screen)
        capturedPixels = pixels
        generation += 1
        let gen = generation
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { [weak self] content, error in
            DispatchQueue.main.async {
                guard let self = self, gen == self.generation else {
                    return
                }
                guard let content = content, let display = content.displays.first(where: { $0.displayID == id }) else {
                    self.fail("no shareable display \(id): \(error?.localizedDescription ?? "not listed")")
                    return
                }
                self.startStream(display: display, content: content, pixels: pixels, generation: gen)
            }
        }
    }

    private func startStream(display: SCDisplay, content: SCShareableContent, pixels: CGSize, generation gen: Int) {
        let me = getpid()
        // Leaving out the whole app also leaves out windows Pointy opens later, like the toolbar's hints.
        let filter: SCContentFilter
        if let app = content.applications.first(where: { $0.processID == me }) {
            filter = SCContentFilter(display: display, excludingApplications: [app], exceptingWindows: [])
        } else {
            filter = SCContentFilter(display: display, excludingWindows: content.windows.filter { $0.owningApplication?.processID == me })
        }
        let config = SCStreamConfiguration()
        config.width = Int(pixels.width)
        config.height = Int(pixels.height)
        // 60 frames a second is plenty for what's under the lens; the lens itself moves at the pointer's pace.
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        config.showsCursor = false
        // The fewest frames in flight ScreenCaptureKit allows. Each is a full-resolution picture of the
        // display, about 60 MB on a 5K one; a frame that finds none free is skipped.
        config.queueDepth = 3

        let sink = FrameSink(generation: gen, loupe: self)
        let stream = SCStream(filter: filter, configuration: config, delegate: sink)
        do {
            try stream.addStreamOutput(sink, type: .screen, sampleHandlerQueue: queue)
        } catch {
            fail("couldn't add stream output: \(error.localizedDescription)")
            return
        }
        self.stream = stream
        self.sink = sink
        stream.startCapture { [weak self] error in
            guard let error = error else {
                return
            }
            DispatchQueue.main.async {
                self?.streamStopped(generation: gen, error: error)
            }
        }
        Log.write("loupe: capturing display \(display.displayID) at \(config.width)x\(config.height)")
    }

    private func stopCapture() {
        generation += 1
        displayID = nil
        capturedPixels = .zero
        hasFrame = false
        if let stream = stream {
            // Held until it has stopped.
            stream.stopCapture { _ in _ = stream }
        }
        stream = nil
        sink = nil
        frame = nil
        drawn = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.contents = nil
        CATransaction.commit()
    }

    fileprivate func streamStopped(generation gen: Int, error: Error) {
        guard gen == generation else {
            return
        }
        fail("capture stopped: \(error.localizedDescription)")
    }

    private func fail(_ reason: String) {
        Log.write("loupe: \(reason)")
        isOn = false
        stopCapture()
        updateVisibility()
        onFailure?()
    }

    fileprivate func show(_ surface: IOSurfaceRef, generation gen: Int) {
        guard gen == generation else {
            return
        }
        frame = surface
        redraw()
        if !hasFrame {
            hasFrame = true
            updateVisibility()
        }
    }

    // MARK: Placing the lens

    /// Centres the lens on the fingertip and picks the part of the screen to magnify. Called with every
    /// pointer frame; `drawing` fades the lens out while a stroke is drawn, so the ink stays in sight.
    func place(cursor: CGPoint, in bounds: CGRect, drawing: Bool) {
        lastCursor = cursor
        lastBounds = bounds
        if drawing != self.drawing {
            self.drawing = drawing
            updateVisibility()
        }
        guard isOn, bounds.width > 0, bounds.height > 0 else {
            return
        }
        let r = (bounds.height * sizeFrac).rounded()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if r != radius {
            layOut(radius: r)
        }
        layer.position = cursor
        CATransaction.commit()
        redraw()
    }

    /// Draws the part of the latest frame under the pointer into the lens.
    private func redraw() {
        guard isOn, let frame = frame, let cursor = lastCursor, radius > 0, lastBounds.width > 0 else {
            return
        }
        let scale = CGFloat(IOSurfaceGetWidth(frame)) / lastBounds.width
        let diameter = (2 * radius * scale).rounded()
        // Near the edge of the screen, magnify the part just inside it rather than smearing the edge pixels.
        let reach = radius / magnification
        let c = CGPoint(x: min(max(cursor.x, reach), lastBounds.width - reach) * scale,
                        y: min(max(cursor.y, reach), lastBounds.height - reach) * scale)
        if let d = drawn, d.frame === frame, d.centre == c, d.magnification == magnification {
            return
        }
        let source = CIImage(ioSurface: frame, options: [.colorSpace: Loupe.sRGB])
        let image = Loupe.lensImage(source, centre: c, diameter: diameter, magnification: magnification)
        guard let out = output(side: Int(diameter)) else {
            return
        }
        let target = CIRenderDestination(ioSurface: out)
        target.colorSpace = Loupe.sRGB
        do {
            try imaging.startTask(toRender: image, to: target).waitUntilCompleted()
        } catch {
            Log.write("loupe: drawing failed: \(error.localizedDescription)")
            return
        }
        drawn = (frame, c, magnification)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.contents = out
        CATransaction.commit()
    }

    /// The next picture to draw into, made again when the lens changes size.
    private func output(side: Int) -> IOSurfaceRef? {
        if outputs.first.map({ IOSurfaceGetWidth($0) != side }) ?? true {
            let props: [CFString: Any] = [
                kIOSurfaceWidth: side, kIOSurfaceHeight: side, kIOSurfaceBytesPerElement: 4,
                kIOSurfacePixelFormat: kCVPixelFormatType_32BGRA,
            ]
            outputs = (0..<3).compactMap { _ in IOSurfaceCreate(props as CFDictionary) }
            if let space = Loupe.sRGB.copyPropertyList() {
                outputs.forEach { IOSurfaceSetValue($0, kIOSurfaceColorSpace, space) }
            }
        }
        guard !outputs.isEmpty else {
            return nil
        }
        nextOutput = (nextOutput + 1) % outputs.count
        return outputs[nextOutput]
    }

    /// The square of `source`, in pixels, `diameter` across, that the lens shows around `centre`. The
    /// crop starts on whole pixels so the scaling works from the screen's own pixels.
    static func lensImage(_ source: CIImage, centre: CGPoint, diameter: CGFloat, magnification m: CGFloat) -> CIImage {
        let side = diameter / m
        let origin = CGPoint(x: (centre.x - side / 2).rounded(.down), y: (centre.y - side / 2).rounded(.down))
        let crop = CGRect(origin: origin, size: CGSize(width: side.rounded(.up) + 1, height: side.rounded(.up) + 1))
        let piece = source.clampedToExtent().cropped(to: crop.insetBy(dx: -3, dy: -3))
            .transformed(by: CGAffineTransform(translationX: -origin.x, y: -origin.y))
        let scaled = CIFilter.lanczosScaleTransform()
        scaled.inputImage = piece
        scaled.scale = Float(m)
        scaled.aspectRatio = 1
        let sharp = CIFilter.unsharpMask()
        sharp.inputImage = scaled.outputImage
        sharp.radius = Float(0.5 * m)
        sharp.intensity = 0.45
        return (sharp.outputImage ?? piece).cropped(to: CGRect(x: 0, y: 0, width: diameter, height: diameter))
    }

    /// For the README pictures: the lens at `cursor` over `screen`, a still picture of the whole of
    /// `bounds`, drawn the way the live lens is, without capturing anything.
    func showStill(_ screen: CGImage, cursor: CGPoint, in bounds: CGRect) {
        let r = (bounds.height * sizeFrac).rounded()
        layOut(radius: r)
        layer.position = cursor
        let scale = CGFloat(screen.width) / bounds.width
        let diameter = (2 * r * scale).rounded()
        let image = Loupe.lensImage(CIImage(cgImage: screen), centre: CGPoint(x: cursor.x * scale, y: cursor.y * scale),
                                    diameter: diameter, magnification: magnification)
        picture.contents = imaging.createCGImage(image, from: CGRect(x: 0, y: 0, width: diameter, height: diameter),
                                                 format: .RGBA8, colorSpace: Loupe.sRGB)
        layer.isHidden = false
        layer.opacity = 1
    }

    private func layOut(radius r: CGFloat) {
        radius = r
        let box = CGRect(x: 0, y: 0, width: 2 * r, height: 2 * r)
        let centre = CGPoint(x: r, y: r)
        layer.bounds = box
        layer.shadowPath = CGPath(ellipseIn: box, transform: nil)
        lens.frame = box
        lens.cornerRadius = r
        picture.frame = box
        shade.frame = box
        sheen.frame = box
        outline.path = CGPath(ellipseIn: box.insetBy(dx: 0.5, dy: 0.5), transform: nil)
        rim.path = CGPath(ellipseIn: box.insetBy(dx: 1.75, dy: 1.75), transform: nil)
        // A thin highlight along the top left of the rim, and a fainter one opposite it.
        let glintPath = CGMutablePath()
        let gr = r - max(4, r * 0.045)
        glintPath.addArc(center: centre, radius: gr, startAngle: .pi * 0.58, endAngle: .pi * 0.9, clockwise: false)
        glintPath.move(to: CGPoint(x: centre.x + gr * cos(.pi * 1.62), y: centre.y + gr * sin(.pi * 1.62)))
        glintPath.addArc(center: centre, radius: gr, startAngle: .pi * 1.62, endAngle: .pi * 1.74, clockwise: false)
        glint.path = glintPath
        glint.lineWidth = max(2, r * 0.022)
        label.frame = CGRect(x: r - 26, y: r * 0.16, width: 52, height: 20)
    }

    private func updateVisibility() {
        let visible = isOn && hasFrame && !suppressed && !drawing
        guard visible != shown else {
            return
        }
        shown = visible
        if visible, let cursor = lastCursor {
            place(cursor: cursor, in: lastBounds, drawing: drawing)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.isHidden = false
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = layer.presentation()?.opacity ?? layer.opacity
        anim.toValue = visible ? 1 : 0
        anim.duration = visible ? 0.18 : 0.12
        layer.opacity = visible ? 1 : 0
        layer.add(anim, forKey: "fade")
        CATransaction.commit()
    }

    // MARK: Magnification

    /// Changes the magnification by a scroll of `delta` points, and shows the new value in the lens.
    func zoom(by delta: CGFloat) {
        guard isOn else {
            return
        }
        setMagnification(magnification * exp(delta * 0.01))
        flashLabel()
        // Saved once scrolling stops, so a scroll doesn't post a settings change for every event.
        saveMagnification?.cancel()
        let save = DispatchWorkItem { [weak self] in
            guard let self = self else {
                return
            }
            self.saveMagnification = nil
            Preferences.loupeMagnification = Double(self.magnification)
        }
        saveMagnification = save
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: save)
    }

    private func setMagnification(_ value: CGFloat) {
        magnification = Loupe.clamped(value)
        if let cursor = lastCursor {
            place(cursor: cursor, in: lastBounds, drawing: drawing)
        }
    }

    private static func clamped(_ value: Double) -> CGFloat {
        clamped(CGFloat(value))
    }

    private static func clamped(_ value: CGFloat) -> CGFloat {
        min(max(value, magnificationRange.lowerBound), magnificationRange.upperBound)
    }

    /// The lens grows and shrinks with the screen, so it covers the same share of a laptop and an ultra-wide.
    private static var sizeFrac: CGFloat {
        CGFloat(min(max(Preferences.loupeSize, Preferences.loupeSizeRange.lowerBound), Preferences.loupeSizeRange.upperBound))
    }

    private func preferencesChanged() {
        sizeFrac = Loupe.sizeFrac
        guard saveMagnification == nil else {
            return
        }
        let saved = Loupe.clamped(Preferences.loupeMagnification)
        if abs(saved - magnification) > 0.001 {
            setMagnification(saved)
        } else if isOn, let cursor = lastCursor {
            // The lens size may have changed.
            place(cursor: cursor, in: lastBounds, drawing: drawing)
        }
    }

    private func flashLabel() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        label.string = String(format: "%.1f×", magnification)
        label.opacity = 1
        CATransaction.commit()
        labelFade?.cancel()
        let fade = DispatchWorkItem { [weak self] in
            self?.label.opacity = 0
        }
        labelFade = fade
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: fade)
    }
}

/// Receives a stream's frames and errors on the capture queue and hands them to the loupe on the main
/// thread, tagged with the stream they came from.
private final class FrameSink: NSObject, SCStreamOutput, SCStreamDelegate {
    let generation: Int
    weak var loupe: Loupe?

    init(generation: Int, loupe: Loupe) {
        self.generation = generation
        self.loupe = loupe
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        // Only complete frames carry a new picture; idle ones mean the screen hasn't changed.
        guard type == .screen, sampleBuffer.isValid,
              let info = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = info.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
              let pixels = sampleBuffer.imageBuffer,
              let surface = CVPixelBufferGetIOSurface(pixels)?.takeUnretainedValue() else {
            return
        }
        let gen = generation
        DispatchQueue.main.async { [weak self] in
            self?.loupe?.show(surface, generation: gen)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        let gen = generation
        DispatchQueue.main.async { [weak self] in
            self?.loupe?.streamStopped(generation: gen, error: error)
        }
    }
}
