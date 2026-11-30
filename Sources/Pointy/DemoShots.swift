import AppKit
import SwiftUI

/// Renders the README screenshots and banner with `--demo-shots <folder>`: a sample results deck on our own
/// blue background, with the real ink, hand and toolbar drawn on top. Run `scripts/make-screenshots.sh`
/// after a UI change to redo them all the same way.
@MainActor
enum DemoShots {
    static let screen = CGSize(width: 1440, height: 900)
    static let scale: CGFloat = 2

    // The sample window, in screen points with y up.
    static let window = CGRect(x: 130, y: 110, width: 1180, height: 740)
    static let titleOrigin = CGPoint(x: 186, y: 706)
    static let subtitleOrigin = CGPoint(x: 188, y: 662)
    static let rows = ["Revenue up 40% from Q2", "Operating margin at 31%", "Two new markets opened"]
    static func rowRect(_ i: Int) -> CGRect { CGRect(x: 186, y: 560 - CGFloat(i) * 92, width: 400, height: 72) }
    static let chart = CGRect(x: 750, y: 250, width: 494, height: 510)
    static let months = ["Q2 25", "Q3 25", "Q4 25", "Q1 26", "Q2 26", "Q3 26"]
    static let values: [CGFloat] = [32, 41, 38, 55, 63, 88]
    static func barRect(_ i: Int) -> CGRect {
        CGRect(x: chart.minX + 30 + CGFloat(i) * 78, y: 300, width: 44, height: values[i] * 3)
    }

    static let title = NSAttributedString(string: "Q3 2026 results", attributes: [
        .font: NSFont.systemFont(ofSize: 44, weight: .bold), .foregroundColor: NSColor(white: 0.1, alpha: 1),
    ])
    static let subtitle = NSAttributedString(string: "Revenue grew in every region this quarter", attributes: [
        .font: NSFont.systemFont(ofSize: 21), .foregroundColor: NSColor(white: 0.25, alpha: 1),
    ])

    static func run(folder: String) {
        _ = NSApplication.shared
        guard #available(macOS 15, *) else {
            print("--demo-shots needs macOS 15 for the background")
            exit(2)
        }
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        Ink.fixedHue = 0.93
        let out = { (name: String) in (folder as NSString).appendingPathComponent(name) }

        shot(out("draw.jpg"), style: .glove, ink: "red", tool: .pen) { view in
            let ink = view.ink
            ink.rainbow = false
            ink.color = Ink.red
            ink.tool = .rectangle
            ink.begin(at: CGPoint(x: rowRect(2).minX - 7, y: rowRect(2).minY - 7), width: view.inkWidth)
            ink.extend(to: CGPoint(x: rowRect(2).maxX + 7, y: rowRect(2).maxY + 7))
            ink.end()
            ink.tool = .stamp
            for i in 0..<3 {
                ink.stamp(at: CGPoint(x: rowRect(i).maxX - 36, y: rowRect(i).midY), width: view.inkWidth)
            }
            ink.tool = .pen
            ink.begin(at: CGPoint(x: 440, y: 232), width: view.inkWidth)
            ink.extend(to: CGPoint(x: 470, y: rowRect(2).minY - 14))
            ink.arrow = true
            ink.end()
            ink.arrow = false
            _ = ink.addText(handwriting("Key point!", color: Ink.red), in: CGRect(x: 360, y: 168, width: 220, height: 56))
            view.setToolBadge(InkTool.pen.symbol)
            return CGPoint(x: barRect(5).maxX - 8, y: barRect(5).maxY - 36)
        }

        // Close-ups for the README's feature tiles: one feature each, cropped to where it happens.
        let left = CGRect(x: 130, y: 270, width: 616, height: 385)

        shot(out("highlight.jpg"), style: .glove, ink: "red", tool: .highlighter,
             crop: CGRect(x: 134, y: 462, width: 616, height: 385)) { view in
            let ink = view.ink
            ink.color = Ink.red
            ink.tool = .highlighter
            let line = CGRect(origin: subtitleOrigin, size: subtitle.size()).insetBy(dx: -2, dy: 1)
            ink.begin(at: CGPoint(x: line.minX, y: line.midY), width: view.inkWidth)
            ink.extend(to: CGPoint(x: line.maxX, y: line.midY))
            ink.markText([line])
            ink.end()
            view.setToolBadge(InkTool.highlighter.symbol)
            return CGPoint(x: line.maxX + 22, y: line.midY + 6)
        }

        shot(out("draw-line.jpg"), style: .glove, ink: "red", tool: .pen,
             crop: CGRect(x: 694, y: 360, width: 616, height: 385)) { view in
            let ink = view.ink
            ink.color = Ink.red
            ink.tool = .pen
            var tops = months.indices.map { CGPoint(x: barRect($0).midX, y: barRect($0).maxY + 34) }
            tops.append(CGPoint(x: tops[tops.count - 1].x + 20, y: tops[tops.count - 1].y + 12))
            // The wiggle settles over the short last stretch, so the line ends in a smooth stroke.
            let last = CGFloat(tops.count - 2)
            let wiggle = { (t: CGFloat) in t < last ? 5 : 5 * max(0, last + 1 - t) }
            var end = tops[0]
            for k in 0...150 {
                let t = CGFloat(k) / 150 * CGFloat(tops.count - 1)
                let i = min(Int(t), tops.count - 2)
                let f = t - CGFloat(i)
                let e = f * f * (3 - 2 * f)
                let p = CGPoint(x: tops[i].x + (tops[i + 1].x - tops[i].x) * f,
                                y: tops[i].y + (tops[i + 1].y - tops[i].y) * e + wiggle(t) * sin(t * 2 * .pi))
                k == 0 ? ink.begin(at: p, width: view.inkWidth) : ink.extend(to: p)
                end = p
            }
            ink.end()
            view.setToolBadge(InkTool.pen.symbol)
            return end
        }

        shot(out("tap.jpg"), style: .glove, ink: "red", tool: .pen, tap: true, crop: left) { view in
            view.press()
            view.held = true
            return CGPoint(x: rowRect(2).minX + 33, y: rowRect(2).midY)
        }

        shot(out("numbers.jpg"), style: .glove, ink: "red", tool: .stamp, crop: left) { view in
            let ink = view.ink
            ink.color = Ink.red
            ink.tool = .stamp
            for i in 0..<2 {
                ink.stamp(at: CGPoint(x: rowRect(i).maxX - 36, y: rowRect(i).midY), width: view.inkWidth)
            }
            view.setToolBadge(InkTool.stamp.symbol)
            return CGPoint(x: rowRect(2).maxX - 36, y: rowRect(2).midY)
        }

        shot(out("notes.jpg"), style: .glove, ink: "red", tool: .text,
             crop: CGRect(x: 130, y: 174, width: 616, height: 385)) { view in
            let ink = view.ink
            // Sized the way the text tool fits a finished note, a little wider than its text.
            let text = handwriting("Best quarter yet!", color: Ink.red)
            let note = ink.addText(text, in: CGRect(x: 230, y: 276, width: ceil(text.size().width) + 16, height: 56))
            ink.select(note)
            view.setToolBadge(InkTool.text.symbol)
            return CGPoint(x: note.frame.maxX + 42, y: note.frame.minY - 4)
        }

        shot(out("spotlight.jpg"), style: .glove, ink: "red", tool: .pen, spotlight: true,
             crop: CGRect(x: 694, y: 360, width: 616, height: 385)) { _ in
            CGPoint(x: barRect(4).midX, y: barRect(4).maxY + 4)
        }

        // A circle, drawn with ⇧ held, around the best quarter.
        shot(out("shapes.jpg"), style: .glove, ink: "red", tool: .ellipse,
             crop: CGRect(x: 694, y: 360, width: 616, height: 385)) { view in
            let ink = view.ink
            ink.color = Ink.red
            ink.tool = .ellipse
            let c = CGPoint(x: barRect(5).midX, y: barRect(5).maxY + 14)
            ink.begin(at: CGPoint(x: c.x - 40, y: c.y - 40), width: view.inkWidth)
            ink.even = true
            ink.extend(to: CGPoint(x: c.x + 40, y: c.y + 30))
            ink.end()
            ink.even = false
            _ = ink.addText(handwriting("Record!", color: Ink.red), in: CGRect(x: c.x - 190, y: c.y + 24, width: 140, height: 56))
            view.setToolBadge(InkTool.ellipse.symbol)
            return CGPoint(x: c.x + 34, y: c.y - 46)
        }

        // Over "Operating margin at 31%", so the lens shows text growing sharper, not just bigger.
        shot(out("loupe.jpg"), style: .glove, ink: "red", tool: .pen, loupe: true,
             crop: CGRect(x: 130, y: 296, width: 616, height: 385)) { _ in
            CGPoint(x: rowRect(1).minX + 190, y: rowRect(1).midY - 16)
        }

        // A glass board over the slide, with a plan sketched on it in ellipses and arrows.
        shot(out("whiteboard.jpg"), style: .glove, ink: "red", tool: .ellipse, whiteboard: .glass,
             crop: CGRect(x: 412, y: 290, width: 616, height: 385)) { view in
            let ink = view.ink
            ink.color = Ink.red
            let steps = ["Plan", "Build", "Ship"]
            let boxes = steps.indices.map { CGRect(x: 446 + CGFloat($0) * 196, y: 432, width: 156, height: 92) }
            ink.tool = .ellipse
            for box in boxes {
                ink.begin(at: CGPoint(x: box.minX, y: box.minY), width: view.inkWidth)
                ink.extend(to: CGPoint(x: box.maxX, y: box.maxY))
                ink.end()
            }
            for (step, box) in zip(steps, boxes) {
                let text = handwriting(step, color: Ink.red)
                let size = text.size()
                _ = ink.addText(text, in: CGRect(x: box.midX - size.width / 2 - 8, y: box.midY - 28,
                                                 width: ceil(size.width) + 16, height: 56))
            }
            ink.tool = .pen
            for i in 0..<2 {
                ink.begin(at: CGPoint(x: boxes[i].maxX + 4, y: boxes[i].midY), width: view.inkWidth)
                ink.extend(to: CGPoint(x: boxes[i + 1].minX - 6, y: boxes[i + 1].midY))
                ink.arrow = true
                ink.end()
                ink.arrow = false
            }
            _ = ink.addText(handwriting("Next week", color: Ink.red), in: CGRect(x: 446, y: 576, width: 220, height: 56))
            view.setToolBadge(InkTool.ellipse.symbol)
            return CGPoint(x: boxes[2].midX + 10, y: boxes[2].minY - 34)
        }

        // A ⌃-click on the chart, after ⌘K, with the toolbar below.
        shot(out("shortcuts.jpg"), style: .glove, ink: "red", tool: .pen, tap: true,
             keys: [.key(code: 40, flags: .maskCommand, isRepeat: false), .click(right: false, flags: .maskControl)],
             crop: CGRect(x: 412, y: 0, width: 616, height: 385)) { _ in
            CGPoint(x: barRect(2).midX, y: barRect(2).midY + 10)
        }

        hands(out("hands.jpg"))

        banner(out("banner.jpg"))
    }

    /// Sets the settings a shot reads, without touching the user's own.
    static func use(style: PointerStyle, ink: String, pointerSize: Double = 0.13, showShortcuts: Bool = false) {
        UserDefaults.standard.setVolatileDomain([
            "pointerStyle": style.rawValue, "inkChoice": ink, "pointerSize": pointerSize, "showShadow": true,
            "penSize": 1.0, "fadeSeconds": 0.0, "textFont": "handwriting", "swingHeight": 1.0,
            "showInkButton": true, "loupeMagnification": 2.0, "loupeSize": 0.16, "showShortcuts": showShortcuts,
        ], forName: UserDefaults.argumentDomain)
    }

    static func handwriting(_ text: String, color: CGColor) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: Preferences.textFont.font(size: 36), .foregroundColor: NSColor(cgColor: color) ?? .red,
        ])
    }

    @available(macOS 15, *)
    static func shot(_ path: String, style: PointerStyle, ink: String, tool: InkTool, spotlight: Bool = false,
                     tap: Bool = false, loupe: Bool = false, whiteboard: WhiteboardStyle? = nil,
                     keys: [Keystroke] = [], crop: CGRect? = nil, draw: (ArmView) -> CGPoint) {
        use(style: style, ink: ink, showShortcuts: !keys.isEmpty)
        guard let ctx = canvas(screen) else {
            return
        }
        drawBackground(ctx, screen)
        drawWindow(ctx)
        if whiteboard == .glass {
            frost(ctx)
        }

        let view = ArmView(frame: NSRect(origin: .zero, size: screen))
        view.setStyle(style)
        let cursor = draw(view)
        view.aim(cursor: cursor)
        if loupe, let still = ctx.makeImage() {
            view.loupe.showStill(still, cursor: cursor, in: CGRect(origin: .zero, size: screen))
        }
        if spotlight {
            dim(ctx, around: cursor)
        }
        if tap {
            ring(ctx, at: cursor)
        }
        view.layer?.render(in: ctx)

        // The toolbar sits along the bottom, below every close-up but the shortcuts one.
        let bar = Toolbar()
        bar.select(style)
        bar.select(tool)
        bar.setHistory(canUndo: !spotlight && !loupe, canRedo: false)
        bar.setSpotlight(spotlight)
        bar.setLoupe(loupe)
        bar.setWhiteboard(whiteboard)
        var barTop: CGFloat = 14
        if let image = bar.snapshot(.bar) {
            let size = CGSize(width: image.size.width, height: image.size.height)
            let frame = CGRect(x: (screen.width - size.width) / 2, y: 14, width: size.width, height: size.height)
            drawPanel(ctx, image, in: frame, radius: 14)
            barTop = frame.maxY
        }
        // Where KeystrokeDisplay puts its pill: centred, 60 points above the toolbar.
        if !keys.isEmpty, let image = KeystrokeDisplay().snapshot(keys) {
            let size = CGSize(width: image.size.width, height: image.size.height)
            drawPanel(ctx, image, in: CGRect(x: (screen.width - size.width) / 2, y: barTop + 60,
                                             width: size.width, height: size.height), radius: 20)
        }
        save(ctx, to: path, crop: crop)
    }

    /// The glass whiteboard, as NSGlassEffectView shows it: the screen behind heavily blurred and lightened.
    /// Drawn here because an offscreen render can't capture the system's blur.
    static func frost(_ ctx: CGContext) {
        guard let image = ctx.makeImage() else {
            return
        }
        let source = CIImage(cgImage: image)
        let blurred = source.clampedToExtent().applyingGaussianBlur(sigma: 16 * scale).cropped(to: source.extent)
        guard let out = CIContext().createCGImage(blurred, from: source.extent) else {
            return
        }
        ctx.saveGState()
        ctx.draw(out, in: CGRect(origin: .zero, size: screen))
        ctx.setFillColor(NSColor(white: 1, alpha: 0.2).cgColor)
        ctx.fill(CGRect(origin: .zero, size: screen))
        ctx.restoreGState()
    }

    @available(macOS 15, *)
    static func banner(_ path: String) {
        let size = CGSize(width: 1200, height: 630)
        guard let ctx = canvas(size) else {
            return
        }
        drawBackground(ctx, size)
        let card = CGRect(x: 155, y: 190, width: 890, height: 345)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 40, color: NSColor(white: 0, alpha: 0.18).cgColor)
        ctx.addPath(CGPath(roundedRect: card, cornerWidth: 40, cornerHeight: 40, transform: nil))
        ctx.setFillColor(NSColor(white: 1, alpha: 0.5).cgColor)
        ctx.fillPath()
        ctx.restoreGState()
        ctx.addPath(CGPath(roundedRect: card.insetBy(dx: 1, dy: 1), cornerWidth: 39, cornerHeight: 39, transform: nil))
        ctx.setStrokeColor(NSColor(white: 1, alpha: 0.75).cgColor)
        ctx.setLineWidth(2)
        ctx.strokePath()

        let navy = NSColor(red: 0.06, green: 0.1, blue: 0.25, alpha: 1)
        let name = NSAttributedString(string: "Pointy", attributes: [.font: rounded(44, .bold), .foregroundColor: navy])
        let headline = NSAttributedString(string: "Point at things on your Mac.", attributes: [
            .font: rounded(64, .heavy), .foregroundColor: navy,
        ])
        let line = NSAttributedString(string: "free · open source · point, tap, draw", attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 24, weight: .regular), .foregroundColor: navy.withAlphaComponent(0.85),
        ])
        withAppKit(ctx) {
            let icon = NSImage(contentsOfFile: ".github/logo.png")
            let nameSize = name.size()
            let total = 76 + 16 + nameSize.width
            let x0 = card.midX - total / 2
            icon?.draw(in: CGRect(x: x0, y: 418, width: 76, height: 76))
            name.draw(at: CGPoint(x: x0 + 92, y: 456 - nameSize.height / 2))
            let h = headline.size()
            headline.draw(at: CGPoint(x: card.midX - h.width / 2, y: 318))
            let l = line.size()
            line.draw(at: CGPoint(x: card.midX - l.width / 2, y: 252))
        }

        // Two hands hold the card up from below, one at each corner. The left one is the right one's
        // pose drawn mirrored, so the two match.
        for (style, mirrored) in [(PointerStyle.glove, true), (PointerStyle(rawValue: "lemon") ?? .coral, false)] {
            use(style: style, ink: "purple", pointerSize: 0.27)
            let view = ArmView(frame: NSRect(origin: .zero, size: size))
            view.setStyle(style)
            view.aim(cursor: CGPoint(x: 960, y: 238))
            ctx.saveGState()
            if mirrored {
                ctx.translateBy(x: size.width, y: 0)
                ctx.scaleBy(x: -1, y: 1)
            }
            view.layer?.render(in: ctx)
            ctx.restoreGState()
        }
        save(ctx, to: path)
    }

    /// Every built-in hand with its name, on the background alone.
    @available(macOS 15, *)
    static func hands(_ path: String) {
        guard let ctx = canvas(screen) else {
            return
        }
        drawBackground(ctx, screen)
        let styles = PointerStyle.builtInHands
        let columns = 9
        let rows = (styles.count + columns - 1) / columns
        let cell = CGSize(width: 148, height: 196)
        let origin = CGPoint(x: (screen.width - cell.width * CGFloat(columns)) / 2,
                             y: (screen.height + cell.height * CGFloat(rows)) / 2)
        let label: [NSAttributedString.Key: Any] = [
            .font: rounded(20, .medium), .foregroundColor: hex(0x101A3F).withAlphaComponent(0.85),
        ]
        for (i, style) in styles.enumerated() {
            let top = CGPoint(x: origin.x + CGFloat(i % columns) * cell.width, y: origin.y - CGFloat(i / columns) * cell.height)
            if let name = style.assetName, let hand = HandAsset.load(name), let image = hand.croppedHand {
                let side: CGFloat = 124
                ctx.saveGState()
                ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 14, color: NSColor(white: 0, alpha: 0.22).cgColor)
                ctx.interpolationQuality = .high
                ctx.draw(image, in: CGRect(x: top.x + (cell.width - side) / 2, y: top.y - 8 - side, width: side, height: side))
                ctx.restoreGState()
            }
            withAppKit(ctx) {
                let text = NSAttributedString(string: style.title, attributes: label)
                text.draw(at: CGPoint(x: top.x + (cell.width - text.size().width) / 2, y: top.y - 8 - 124 - 32))
            }
        }
        save(ctx, to: path)
    }

    // MARK: Drawing

    static func canvas(_ size: CGSize) -> CGContext? {
        let ctx = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
                            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.scaleBy(x: scale, y: scale)
        return ctx
    }

    static func withAppKit(_ ctx: CGContext, _ body: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        body()
        NSGraphicsContext.restoreGraphicsState()
    }

    static func rounded(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        return base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? base
    }

    static func hex(_ v: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255,
                blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }

    /// The shared blue background: a soft mesh gradient, made here so it's ours to publish.
    @available(macOS 15, *)
    static func drawBackground(_ ctx: CGContext, _ size: CGSize) {
        let c = { (v: UInt32) in Color(nsColor: hex(v)) }
        let mesh = MeshGradient(width: 4, height: 4, points: [
            [0, 0], [0.33, 0], [0.66, 0], [1, 0],
            [0, 0.33], [0.40, 0.22], [0.72, 0.40], [1, 0.30],
            [0, 0.70], [0.28, 0.62], [0.62, 0.78], [1, 0.66],
            [0, 1], [0.33, 1], [0.66, 1], [1, 1],
        ], colors: [
            c(0x7C9BEE), c(0x93B1F4), c(0x8C9CF0), c(0x7E86E6),
            c(0x6C8CE8), c(0xB4CBF8), c(0x8FA6F2), c(0x7480E2),
            c(0x5F80E0), c(0x8EAAF2), c(0xA9BEF6), c(0x6E7FE0),
            c(0x5674D8), c(0x6C8BE6), c(0x7F97EC), c(0x6470D8),
        ], smoothsColors: true).frame(width: size.width, height: size.height)
        let renderer = ImageRenderer(content: mesh)
        renderer.scale = scale
        if let image = renderer.cgImage {
            ctx.draw(image, in: CGRect(origin: .zero, size: size))
        }
    }

    static func drawWindow(_ ctx: CGContext) {
        let shape = CGPath(roundedRect: window, cornerWidth: 14, cornerHeight: 14, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 50, color: NSColor(white: 0, alpha: 0.3).cgColor)
        ctx.addPath(shape)
        ctx.setFillColor(.white)
        ctx.fillPath()
        ctx.restoreGState()

        // Title bar with the three window buttons.
        ctx.saveGState()
        ctx.addPath(shape)
        ctx.clip()
        ctx.setFillColor(hex(0xF3F4F7).cgColor)
        ctx.fill(CGRect(x: window.minX, y: window.maxY - 52, width: window.width, height: 52))
        ctx.setFillColor(hex(0xE3E5EA).cgColor)
        ctx.fill(CGRect(x: window.minX, y: window.maxY - 53, width: window.width, height: 1))
        ctx.restoreGState()
        for (i, color) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() {
            ctx.setFillColor(hex(UInt32(color)).cgColor)
            ctx.fillEllipse(in: CGRect(x: window.minX + 20 + CGFloat(i) * 20, y: window.maxY - 32, width: 12, height: 12))
        }

        withAppKit(ctx) {
            title.draw(at: titleOrigin)
            subtitle.draw(at: subtitleOrigin)

            let rowFont = NSFont.systemFont(ofSize: 20, weight: .medium)
            for (i, text) in rows.enumerated() {
                let r = rowRect(i)
                hex(0xF4F5F8).setFill()
                NSBezierPath(roundedRect: r, xRadius: 14, yRadius: 14).fill()
                let box = NSBezierPath(ovalIn: CGRect(x: r.minX + 22, y: r.midY - 11, width: 22, height: 22))
                hex(0xB9BECB).setStroke()
                box.lineWidth = 2
                box.stroke()
                let s = NSAttributedString(string: text, attributes: [.font: rowFont, .foregroundColor: NSColor(white: 0.15, alpha: 1)])
                s.draw(at: CGPoint(x: r.minX + 60, y: r.midY - s.size().height / 2))
            }

            hex(0xF7F8FB).setFill()
            NSBezierPath(roundedRect: chart, xRadius: 18, yRadius: 18).fill()
            NSAttributedString(string: "Revenue by quarter", attributes: [
                .font: NSFont.systemFont(ofSize: 21, weight: .semibold), .foregroundColor: NSColor(white: 0.12, alpha: 1),
            ]).draw(at: CGPoint(x: chart.minX + 30, y: chart.maxY - 56))
            NSAttributedString(string: "Millions, 2025–2026", attributes: [
                .font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor(white: 0.5, alpha: 1),
            ]).draw(at: CGPoint(x: chart.minX + 30, y: chart.maxY - 82))
            hex(0xE3E5EA).setFill()
            NSRect(x: chart.minX + 30, y: 299, width: chart.width - 60, height: 1).fill()
            let small = NSFont.systemFont(ofSize: 14)
            for i in months.indices {
                let b = barRect(i)
                (i == months.count - 1 ? hex(0x4F5BD5) : hex(0x9AA5F2)).setFill()
                NSBezierPath(roundedRect: b, xRadius: 8, yRadius: 8).fill()
                let m = NSAttributedString(string: months[i], attributes: [.font: small, .foregroundColor: NSColor(white: 0.5, alpha: 1)])
                m.draw(at: CGPoint(x: b.midX - m.size().width / 2, y: 272))
                let v = NSAttributedString(string: "\(Int(values[i] * 10))", attributes: [
                    .font: NSFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: NSColor(white: 0.3, alpha: 1),
                ])
                v.draw(at: CGPoint(x: b.midX - v.size().width / 2, y: b.maxY + 6))
            }
        }
    }

    /// The spotlight, drawn here because an offscreen render skips the app's mask. Same size, feather and
    /// darkness as ArmView's.
    static func dim(_ ctx: CGContext, around p: CGPoint) {
        let r = screen.height * 0.17
        let outer = r * 1.35
        ctx.saveGState()
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.setFillColor(NSColor(white: 0, alpha: 0.6).cgColor)
        ctx.fill(CGRect(origin: .zero, size: screen))
        ctx.setBlendMode(.destinationOut)
        let colors = [NSColor.black.cgColor, NSColor.black.cgColor, NSColor.black.withAlphaComponent(0).cgColor] as CFArray
        if let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, r / outer, 1]) {
            ctx.drawRadialGradient(g, startCenter: p, startRadius: 0, endCenter: p, endRadius: outer, options: [])
        }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    /// The tap ring partway through spreading out, as ArmView.ripple draws it: red ink, a soft shadow.
    static func ring(_ ctx: CGContext, at p: CGPoint) {
        let r = max(22, screen.height * 0.022)
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 2, color: NSColor(white: 0, alpha: 0.3).cgColor)
        ctx.setStrokeColor(Ink.red.copy(alpha: 0.8) ?? Ink.red)
        ctx.setLineWidth(3)
        ctx.strokeEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
        ctx.restoreGState()
    }

    /// A toolbar part as it looks on screen: rounded, with the panel's soft shadow.
    static func drawPanel(_ ctx: CGContext, _ image: NSBitmapImageRep, in frame: CGRect, radius: CGFloat) {
        guard let cg = image.cgImage else {
            return
        }
        let shape = CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 24, color: NSColor(white: 0, alpha: 0.35).cgColor)
        ctx.addPath(shape)
        ctx.setFillColor(NSColor(white: 0.16, alpha: 1).cgColor)
        ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(shape)
        ctx.clip()
        ctx.draw(cg, in: frame)
        ctx.restoreGState()
    }

    /// Saves the picture as a JPEG, or only the `crop` part of it, given in points with y up.
    static func save(_ ctx: CGContext, to path: String, crop: CGRect? = nil) {
        let height = CGFloat(ctx.height) / scale
        let part = crop.map { CGRect(x: $0.minX * scale, y: (height - $0.maxY) * scale, width: $0.width * scale, height: $0.height * scale) }
        guard let whole = ctx.makeImage(), let image = part.map({ whole.cropping(to: $0) }) ?? whole,
              let data = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.88]) else {
            return
        }
        try? data.write(to: URL(fileURLWithPath: path))
        print("rendered \(path)")
    }
}
