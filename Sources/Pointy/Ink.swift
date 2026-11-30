import AppKit

/// What a drag draws: a freehand line, a rectangle from corner to corner, or a level highlighter stroke.
/// The text tool types text, and moves and resizes text already placed.
enum InkTool: CaseIterable {
    case pen, rectangle, ellipse, highlighter, eraser, text, stamp

    var title: String {
        switch self {
        case .pen: return "Pen"
        case .rectangle: return "Rectangle"
        case .ellipse: return "Ellipse"
        case .highlighter: return "Highlighter"
        case .eraser: return "Eraser"
        case .text: return "Text: click to type, drag text to move it"
        case .stamp: return "Numbers: click to place 1, 2, 3…"
        }
    }

    var symbol: String {
        switch self {
        case .pen: return "scribble"
        case .rectangle: return "rectangle"
        case .ellipse: return "oval"
        case .highlighter: return "highlighter"
        case .eraser: return "eraser"
        case .text: return "textformat"
        case .stamp: return "1.circle"
        }
    }
}

final class Ink {
    let layer = CALayer()

    // With the trail setting, nothing is erased while you hold the button. When you let go, an
    // eraser waits `trailDelay`, then follows the line from its start at a steady speed, so long
    // lines take longer to go than short ones.
    private var trailDelay: CFTimeInterval { Preferences.trailDelay }
    private var eraseSpeed: CGFloat { CGFloat(Preferences.trailSpeed) }

    static let purple = CGColor(srgbRed: 0.53, green: 0.33, blue: 0.95, alpha: 1)
    static let red = CGColor(srgbRed: 1.0, green: 0.16, blue: 0.12, alpha: 1)

    static func hex(_ v: UInt32) -> CGColor {
        CGColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
    static let highlight = CGColor(srgbRed: 1.0, green: 0.86, blue: 0.0, alpha: 0.38)
    var color = Ink.purple
    var tool = InkTool.pen {
        didSet {
            if tool != .text {
                select(nil)
            }
        }
    }
    /// Rainbow ink: the colour drifts slowly through the hues along the stroke, from a random start.
    var rainbow = false
    /// Where rainbow lines start on the colour wheel, for screenshots that must come out the same each time.
    static var fixedHue: CGFloat?
    /// The tool the current stroke started with, so switching tools mid-drag doesn't change it.
    private var strokeTool = InkTool.pen
    private var strokeRainbow = false
    /// The highlighter's see-through colour for this stroke: the ink colour, or yellow with rainbow ink.
    private var strokeHighlight = Ink.highlight
    /// The highlighter's lines of text, in the ink layer's coordinates. Nil until text is found under
    /// the drag. Until the first lookup answers, the highlighter draws nothing; with no text it draws a
    /// marker stroke that follows the pointer.
    private var textLines: [CGRect]?
    private var textLookedUp = false
    /// Lookups in a row that found no text. The first movement often lands between lines, so the marker
    /// only takes over after a few, or it would flash yellow before the text marks.
    private var missedLookups = 0
    private var baseHue: CGFloat = 0
    /// Rainbow strokes are drawn as short coloured pieces, each a sublayer with its own bit of the line.
    /// Pieces behind the pen don't change, so only the last few are redrawn as the line grows.
    private var pieces: [CAShapeLayer] = []
    private var settledPieces = 0
    private var pieceLength: CGFloat = 6
    /// How far along the stroke the colour takes to go once round the colour wheel. Long, so the
    /// colour drifts through many shades of one hue before it reaches the next.
    private static let hueCycle: CGFloat = 2200
    var scale: CGFloat = 2
    private let fadeDuration: CFTimeInterval = 0.6

    var arrow = false {
        didSet {
            if arrow != oldValue {
                redraw()
            }
        }
    }

    /// Keeps the rectangle a square and the ellipse a circle, while ⇧ is held.
    var even = false {
        didSet {
            if even != oldValue {
                redraw()
            }
        }
    }

    /// Where a shape's box ends: at the pointer, or with ⇧ at the corner of a square towards it, as
    /// big as the box's longer side.
    private func boxEnd(_ first: CGPoint, _ last: CGPoint) -> CGPoint {
        guard even, strokeTool == .rectangle || strokeTool == .ellipse else {
            return last
        }
        let side = max(abs(last.x - first.x), abs(last.y - first.y))
        return CGPoint(x: first.x + (last.x < first.x ? -side : side), y: first.y + (last.y < first.y ? -side : side))
    }

    private var stroke: CAShapeLayer?
    private var points: [CGPoint] = []

    var isDrawing: Bool { stroke != nil || eraseMask != nil || textDrag != nil }

    // The text tool moves text, or resizes it from the handle at its bottom right corner.
    private var selected: CATextLayer?
    private var selectionBox: CAShapeLayer?
    private struct TextDrag {
        let layer: CATextLayer
        let resizing: Bool
        let startFrame: CGRect
        let startPoint: CGPoint
        let text: NSAttributedString
    }
    private var textDrag: TextDrag?
    private static let handle: CGFloat = 9

    // The eraser rubs out ink it passes over. Each erase gathers the ink already drawn into a group
    // and masks it with "everything except the eraser's path", so ink drawn later isn't affected.
    private var eraseMask: CAShapeLayer?
    private var eraseGroup: CALayer?
    private var eraseRing: CAShapeLayer?

    // Lines kept until cleared are painted into one picture, so a screen full of them costs no more
    // to show than one. Lines that fade stay layers of their own until they're gone.
    private var canvas: CALayer?
    private var canvasContext: CGContext?
    private var erasePath = CGMutablePath()
    private var eraseWidth: CGFloat = 30

    init() {
        layer.masksToBounds = false
    }

    func begin(at point: CGPoint, width: CGFloat) {
        if tool == .text {
            beginTextDrag(at: point)
            return
        }
        if tool == .eraser {
            beginErase(at: point, width: width)
            return
        }
        guard tool != .stamp else {
            return
        }
        strokeTool = tool
        strokeRainbow = rainbow && tool != .highlighter
        baseHue = Ink.fixedHue ?? CGFloat.random(in: 0..<1)
        pieces = []
        settledPieces = 0
        textLines = nil
        textLookedUp = false
        missedLookups = 0
        let s = CAShapeLayer()
        s.strokeColor = color
        s.fillColor = nil
        s.lineWidth = width
        s.lineCap = .round
        s.lineJoin = .round
        if strokeTool == .highlighter {
            // Tall enough to cover a line of text, with square ends like a marker's chisel tip.
            strokeHighlight = rainbow ? Ink.highlight : (color.copy(alpha: 0.38) ?? Ink.highlight)
            s.strokeColor = strokeHighlight
            s.lineWidth = max(20, width * 4)
            s.lineCap = .butt
        } else {
            s.shadowColor = NSColor.black.cgColor
            s.shadowOpacity = 0.18
            s.shadowRadius = 1.5
            s.shadowOffset = CGSize(width: 1, height: -1.5)
        }
        if strokeRainbow {
            s.strokeColor = nil
        }
        layer.addSublayer(s)
        stroke = s
        points = [point]
        redraw()
    }

    /// Shows the highlighter's marks on these lines of text. Nil (no text found) keeps marks already
    /// shown, so crossing a gap between paragraphs doesn't drop them, or else shows the marker stroke.
    func markText(_ lines: [CGRect]?) {
        guard stroke != nil, strokeTool == .highlighter else {
            return
        }
        if let lines = lines {
            textLines = lines
            missedLookups = 0
            textLookedUp = true
        } else {
            missedLookups += 1
            textLookedUp = textLines != nil || missedLookups >= 3
        }
        redraw()
    }

    var isHighlighting: Bool { stroke != nil && strokeTool == .highlighter }

    func extend(to point: CGPoint) {
        if let drag = textDrag {
            moveText(drag, to: point)
            return
        }
        if eraseMask != nil {
            erasePath.addLine(to: point)
            updateErase(at: point)
            return
        }
        guard stroke != nil, let last = points.last else {
            return
        }
        if hypot(point.x - last.x, point.y - last.y) < 1.5 {
            return
        }
        points.append(point)
        redraw()
    }

    func end() {
        if let drag = textDrag {
            textDrag = nil
            let t = drag.layer
            let (frame0, text0) = (drag.startFrame, drag.text)
            let (frame1, text1) = (t.frame, t.string)
            if frame0 != frame1 {
                record(undo: { t.string = text0; t.frame = frame0 }, redo: { t.string = text1; t.frame = frame1 },
                       stale: { t.superlayer == nil })
            }
            return
        }
        if eraseMask != nil {
            finishErase()
            return
        }
        guard let s = stroke else {
            return
        }
        stroke = nil
        let length = lineLength() + headLength(s)
        // Each part with where it starts and ends along the line, as fractions of its length.
        let erasable: [(layer: CAShapeLayer, from: CGFloat, to: CGFloat)] = pieces.isEmpty
            ? [(s, 0, 1)]
            : pieces.enumerated().map { i, piece in
                (piece, min(1, CGFloat(i) * pieceLength / max(1, length)), min(1, CGFloat(i + 1) * pieceLength / max(1, length)))
            }
        let marksText = textLines != nil
        points = []
        pieces = []
        textLines = nil
        arrow = false
        switch Preferences.fade {
        case .trail where marksText:
            // A text highlight is filled, not stroked, so it fades instead of being erased along a line.
            freeze(s)
            fade(s, after: trailDelay + 0.4, over: fadeDuration)
            recordAdded(s)
        case .trail:
            erase(s, parts: erasable, length: length)
            recordAdded(s)
        case .keep:
            bake(s)
        case .after(let seconds):
            freeze(s)
            fade(s, after: max(0.5, seconds), over: fadeDuration)
            recordAdded(s)
        }
    }

    // MARK: Numbered stamps

    /// The number the next stamp shows. Erase all starts again from 1.
    private var nextStamp = 1
    private var stampHue = CGFloat.random(in: 0..<1)

    /// Places a numbered circle at `point`, in the ink colour, or the next hue along for rainbow ink.
    func stamp(at point: CGPoint, width: CGFloat) {
        let r = max(14, width * 2.8)
        let fill: CGColor
        if rainbow {
            stampHue = (stampHue + 0.11).truncatingRemainder(dividingBy: 1)
            fill = NSColor(hue: stampHue, saturation: 0.82, brightness: 0.92, alpha: 1).cgColor
        } else {
            fill = color
        }
        let circle = CAShapeLayer()
        circle.path = CGPath(ellipseIn: CGRect(x: point.x - r, y: point.y - r, width: 2 * r, height: 2 * r), transform: nil)
        circle.fillColor = fill
        circle.strokeColor = NSColor.white.cgColor
        circle.lineWidth = max(2, r * 0.13)
        circle.shadowColor = NSColor.black.cgColor
        circle.shadowOpacity = 0.25
        circle.shadowRadius = 2
        circle.shadowOffset = CGSize(width: 1, height: -1.5)
        // Light colours, such as white ink, get a dark number and edge so the stamp stays readable.
        let rgb = NSColor(cgColor: fill)?.usingColorSpace(.sRGB)
        let light = rgb.map { 0.299 * $0.redComponent + 0.587 * $0.greenComponent + 0.114 * $0.blueComponent > 0.7 } ?? false
        let ink: NSColor = light ? NSColor(white: 0.1, alpha: 1) : .white
        circle.strokeColor = light ? NSColor(white: 0, alpha: 0.35).cgColor : NSColor.white.cgColor
        let label = CATextLayer()
        label.name = Ink.stampLabel
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let font = NSFont.systemFont(ofSize: r * (nextStamp > 9 ? 0.9 : 1.1), weight: .bold)
        label.string = NSAttributedString(string: "\(nextStamp)", attributes: [
            .font: font, .foregroundColor: ink, .paragraphStyle: paragraph,
        ])
        let height = ceil(font.ascender - font.descender)
        label.frame = CGRect(x: point.x - r, y: point.y - height / 2 + font.descender / 4, width: 2 * r, height: height)
        label.contentsScale = scale
        label.alignmentMode = .center
        circle.addSublayer(label)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.addSublayer(circle)
        CATransaction.commit()
        nextStamp += 1
        switch Preferences.fade {
        case .keep:
            bake(circle)
        case .after(let seconds):
            freeze(circle)
            fade(circle, after: max(0.5, seconds), over: fadeDuration)
            recordAdded(circle)
        case .trail:
            fade(circle, after: trailDelay + 1.5, over: fadeDuration)
            recordAdded(circle)
        }
        amendLast(undo: { [weak self] in self?.nextStamp -= 1 }, redo: { [weak self] in self?.nextStamp += 1 })
    }

    private static let stampLabel = "stamp"

    // MARK: Undo

    /// One change to the drawing, and how to take it back and do it again. A change to ink that has
    /// since faded away is stale, and Undo skips it.
    private struct Step {
        var undo: () -> Void
        var redo: () -> Void
        var stale: () -> Bool
    }
    private var undoSteps: [Step] = [] {
        didSet { onHistoryChange?() }
    }
    private var redoSteps: [Step] = [] {
        didSet { onHistoryChange?() }
    }
    /// Called when Undo or Redo becomes possible or not, for the toolbar's buttons.
    var onHistoryChange: (() -> Void)?
    var canUndo: Bool { !undoSteps.isEmpty }
    var canRedo: Bool { !redoSteps.isEmpty }
    private static let maxSteps = 60

    private func record(undo: @escaping () -> Void, redo: @escaping () -> Void, stale: @escaping () -> Bool = { false }) {
        undoSteps.append(Step(undo: undo, redo: redo, stale: stale))
        if undoSteps.count > Ink.maxSteps {
            undoSteps.removeFirst()
        }
        redoSteps = []
    }

    /// Adds more to the last step, such as the stamp number going back with the stamp.
    private func amendLast(undo: @escaping () -> Void, redo: @escaping () -> Void) {
        guard var last = undoSteps.popLast() else {
            return
        }
        let (u, r) = (last.undo, last.redo)
        last.undo = { u(); undo() }
        last.redo = { r(); redo() }
        undoSteps.append(last)
    }

    /// Makes the last two steps one, so Undo takes back an edit of text in one go.
    func joinLastSteps() {
        guard undoSteps.count >= 2, let second = undoSteps.popLast(), let first = undoSteps.popLast() else {
            return
        }
        undoSteps.append(Step(undo: { second.undo(); first.undo() }, redo: { first.redo(); second.redo() },
                              stale: { first.stale() && second.stale() }))
    }

    /// A layer added on top of the ink: Undo takes it off again.
    private func recordAdded(_ l: CALayer) {
        let host = layer
        var undone = false
        record(undo: { undone = true; l.removeFromSuperlayer() },
               redo: { undone = false; host.addSublayer(l) },
               stale: { !undone && l.superlayer == nil })
    }

    func undo() {
        guard !isDrawing else {
            return
        }
        while let step = undoSteps.popLast() {
            if step.stale() {
                continue
            }
            select(nil)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            step.undo()
            CATransaction.commit()
            redoSteps.append(step)
            return
        }
    }

    func redo() {
        guard !isDrawing, let step = redoSteps.popLast() else {
            return
        }
        select(nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        step.redo()
        CATransaction.commit()
        undoSteps.append(step)
    }

    /// Clears the drawing so Undo can bring it back, for the toolbar's Erase all and its shortcut.
    func eraseAll() {
        guard !isDrawing else {
            return
        }
        select(nil)
        let saved = layer.sublayers ?? []
        // With every mark already faded there is nothing to undo, but numbers still start again at 1.
        guard !saved.isEmpty else {
            nextStamp = 1
            return
        }
        let (savedCanvas, savedContext, savedStamp) = (canvas, canvasContext, nextStamp)
        let host = layer
        let wipe = { [weak self] in
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            host.sublayers?.forEach { $0.removeFromSuperlayer() }
            CATransaction.commit()
            self?.canvas = nil
            self?.canvasContext = nil
            self?.nextStamp = 1
        }
        wipe()
        record(undo: { [weak self] in
            saved.forEach { host.addSublayer($0) }
            self?.canvas = savedCanvas
            self?.canvasContext = savedContext
            self?.nextStamp = savedStamp
        }, redo: wipe)
    }

    func clear() {
        stroke = nil
        selected = nil
        selectionBox = nil
        textDrag = nil
        eraseMask = nil
        eraseGroup = nil
        eraseRing = nil
        canvas = nil
        canvasContext = nil
        points = []
        nextStamp = 1
        undoSteps = []
        redoSteps = []
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
    }

    /// Only the pen draws arrows.
    private var isArrow: Bool { arrow && strokeTool == .pen }

    private func lineLength() -> CGFloat {
        if let first = points.first, let last = points.last.map({ boxEnd(points[0], $0) }) {
            switch strokeTool {
            case .rectangle:
                return 2 * (abs(last.x - first.x) + abs(last.y - first.y))
            case .ellipse:
                // Ramanujan's approximation of the perimeter.
                let a = abs(last.x - first.x) / 2, b = abs(last.y - first.y) / 2
                return .pi * (3 * (a + b) - ((3 * a + b) * (a + 3 * b)).squareRoot())
            case .highlighter:
                break
            case .pen where isArrow:
                return hypot(last.x - first.x, last.y - first.y)
            case .pen, .eraser, .text, .stamp:
                break
            }
        }
        return zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }

    // Erases the finished line from its start, `trailDelay` after release, at a steady speed. A rainbow
    // stroke erases piece by piece, each starting when the eraser reaches it.
    private func erase(_ s: CAShapeLayer, parts: [(layer: CAShapeLayer, from: CGFloat, to: CGFloat)], length: CGFloat) {
        let duration = max(0.05, CFTimeInterval(length / eraseSpeed))
        let now = CACurrentMediaTime()
        for (part, from, to) in parts {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            part.strokeStart = 1
            CATransaction.commit()
            let anim = CABasicAnimation(keyPath: "strokeStart")
            anim.fromValue = 0
            anim.toValue = 1
            anim.beginTime = now + trailDelay + CFTimeInterval(from) * duration
            anim.duration = max(0.001, CFTimeInterval(to - from) * duration)
            anim.timingFunction = CAMediaTimingFunction(name: .linear)
            anim.fillMode = .backwards
            part.add(anim, forKey: "trail")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + trailDelay + duration) { [weak s] in
            s?.removeFromSuperlayer()
        }
    }

    // The arrowhead's two strokes are drawn after the line, so the eraser reaches them last.
    private func headLength(_ s: CAShapeLayer) -> CGFloat {
        isArrow ? 2 * headSize(s) : 0
    }

    private func headSize(_ s: CAShapeLayer) -> CGFloat {
        max(14, s.lineWidth * 3.2)
    }

    private func freeze(_ s: CAShapeLayer) {
        guard let path = s.path else {
            return
        }
        let pad = s.lineWidth / 2 + s.shadowRadius * 3 + max(abs(s.shadowOffset.width), abs(s.shadowOffset.height)) + 2
        let box = path.boundingBoxOfPath.insetBy(dx: -pad, dy: -pad).integral
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        s.bounds = box
        s.position = CGPoint(x: box.midX, y: box.midY)
        s.rasterizationScale = scale
        s.shouldRasterize = true
        CATransaction.commit()
    }

    private func fade(_ s: CALayer, after delay: CFTimeInterval, over duration: CFTimeInterval) {
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = 1
        anim.toValue = 0
        anim.beginTime = CACurrentMediaTime() + delay
        anim.duration = duration
        anim.timingFunction = CAMediaTimingFunction(name: .easeIn)
        anim.fillMode = .forwards
        anim.isRemovedOnCompletion = false
        s.add(anim, forKey: "fade")
        DispatchQueue.main.asyncAfter(deadline: .now() + delay + duration) { [weak s] in
            s?.removeFromSuperlayer()
        }
    }

    private func redraw() {
        guard let s = stroke, let first = points.first else {
            return
        }
        // Without this, Core Animation fades colour changes in over a quarter second: switching the
        // highlighter from its marker stroke to filled text marks would flash a thick yellow outline.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let path: CGMutablePath
        switch strokeTool {
        case .rectangle:
            path = CGMutablePath()
            let last = boxEnd(first, points.last ?? first)
            path.addRect(CGRect(x: min(first.x, last.x), y: min(first.y, last.y),
                                width: abs(last.x - first.x), height: abs(last.y - first.y)))
        case .ellipse:
            // Drawn in the box dragged out, like the rectangle, starting at the top so a trail eraser
            // goes round it the way a hand would.
            path = CGMutablePath()
            path.addLines(between: ellipsePoints(first, boxEnd(first, points.last ?? first)))
        case .highlighter:
            path = CGMutablePath()
            if let lines = textLines {
                // Each line of text gets its own softly rounded mark, like a text selection.
                for r in lines {
                    let box = r.insetBy(dx: -2, dy: -1)
                    path.addRoundedRect(in: box, cornerWidth: 3, cornerHeight: 3)
                }
                s.fillColor = strokeHighlight
                s.strokeColor = nil
            } else if textLookedUp {
                // No readable text, over an image for example: a see-through marker pen.
                path.addPath(smoothPath(first))
                s.fillColor = nil
                s.strokeColor = strokeHighlight
                s.lineCap = .round
            }
        case .pen where isArrow:
            // An arrow is a straight line from where the drag started to the pointer.
            path = straightPath(first)
            addHead(to: path, size: headSize(s))
        case .pen, .eraser, .text, .stamp:
            path = smoothPath(first)
        }
        s.path = path
        if strokeRainbow {
            colourPieces(of: s)
        }
    }

    /// The ellipse in the box from `a` to `b`, as points close enough together to draw it with straight lines.
    private func ellipsePoints(_ a: CGPoint, _ b: CGPoint) -> [CGPoint] {
        let c = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        let rx = abs(b.x - a.x) / 2, ry = abs(b.y - a.y) / 2
        let count = max(24, Int((max(rx, ry) * 0.8).rounded()))
        return (0...count).map { i in
            let t = CGFloat.pi / 2 - 2 * .pi * CGFloat(i) / CGFloat(count)
            return CGPoint(x: c.x + rx * cos(t), y: c.y + ry * sin(t))
        }
    }

    /// The stroke as lines of points, close enough together along curves that straight pieces follow
    /// them, and how far along it the line is settled: a new point only changes the line after that.
    private func polylines() -> (lines: [[CGPoint]], settled: CGFloat) {
        guard let first = points.first, let last = points.last else {
            return ([], 0)
        }
        switch strokeTool {
        case .rectangle:
            let last = boxEnd(first, last)
            return ([[first, CGPoint(x: last.x, y: first.y), last, CGPoint(x: first.x, y: last.y), first]], 0)
        case .ellipse:
            return ([ellipsePoints(first, boxEnd(first, last))], 0)
        case .pen where isArrow:
            var lines = [[first, last]]
            let length = hypot(last.x - first.x, last.y - first.y)
            if length > 1, let s = stroke {
                let head = min(headSize(s), length * 0.8)
                let angle = atan2(last.y - first.y, last.x - first.x)
                for side: CGFloat in [-1, 1] {
                    let a = angle + .pi + side * .pi / 7
                    lines.append([last, CGPoint(x: last.x + cos(a) * head, y: last.y + sin(a) * head)])
                }
            }
            return (lines, 0)
        default:
            // The same curve as smoothPath: quadratic curves through the midpoints, sampled every 2 points.
            var line = [first]
            var settled: CGFloat = 0
            func add(_ p: CGPoint) {
                if let q = line.last {
                    settled += hypot(p.x - q.x, p.y - q.y)
                }
                line.append(p)
            }
            for i in 1..<max(1, points.count) {
                let prev = points[i - 1]
                let p = points[i]
                let start = line.last ?? first
                let end = CGPoint(x: (prev.x + p.x) / 2, y: (prev.y + p.y) / 2)
                let steps = max(1, Int(hypot(end.x - start.x, end.y - start.y) / 2))
                for k in 1...steps {
                    let t = CGFloat(k) / CGFloat(steps)
                    let u = 1 - t
                    add(CGPoint(x: u * u * start.x + 2 * u * t * prev.x + t * t * end.x,
                                y: u * u * start.y + 2 * u * t * prev.y + t * t * end.y))
                }
            }
            // Everything up to the last midpoint stays; the short line on to the pointer moves.
            let fixed = settled
            line.append(last)
            return ([line], points.count > 2 ? fixed : 0)
        }
    }

    /// Splits the stroke into short pieces along its length, each a slightly different hue. Pieces the
    /// line has settled past are left alone.
    private func colourPieces(of s: CAShapeLayer) {
        let (lines, settled) = polylines()
        let segments = lines.flatMap { line in zip(line, line.dropFirst()).map { ($0, $1) } }
        let total = segments.reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
        // Straight shapes change all over with each move, so they get fewer, longer pieces.
        pieceLength = strokeTool == .pen && !isArrow ? 6 : max(6, total / 160)
        let count = max(1, Int((total / pieceLength).rounded(.up)))
        let open = min(settledPieces, count)
        var paths = (open..<count).map { _ in CGMutablePath() }
        var walked: CGFloat = 0
        for (a, b) in segments {
            let len = hypot(b.x - a.x, b.y - a.y)
            guard len > 0 else {
                continue
            }
            var t0: CGFloat = 0
            while t0 < len {
                let index = min(count - 1, Int((walked + t0) / pieceLength))
                let t1 = min(len, max(t0 + 0.01, CGFloat(index + 1) * pieceLength - walked))
                if index >= open {
                    let from = CGPoint(x: a.x + (b.x - a.x) * t0 / len, y: a.y + (b.y - a.y) * t0 / len)
                    let to = CGPoint(x: a.x + (b.x - a.x) * t1 / len, y: a.y + (b.y - a.y) * t1 / len)
                    let path = paths[index - open]
                    if path.isEmpty || path.currentPoint != from {
                        path.move(to: from)
                    }
                    path.addLine(to: to)
                }
                t0 = t1
            }
            walked += len
        }
        if total == 0, let p = points.first, let path = paths.first {
            // A click without a drag draws a dot.
            path.move(to: p)
            path.addLine(to: p)
        }
        while pieces.count < count {
            let piece = CAShapeLayer()
            piece.fillColor = nil
            piece.lineWidth = s.lineWidth
            piece.lineCap = .round
            piece.lineJoin = .round
            s.addSublayer(piece)
            pieces.append(piece)
        }
        while pieces.count > count {
            pieces.removeLast().removeFromSuperlayer()
        }
        for i in open..<count {
            let hue = (baseHue + CGFloat(i) * pieceLength / Ink.hueCycle).truncatingRemainder(dividingBy: 1)
            pieces[i].path = paths[i - open]
            pieces[i].strokeColor = NSColor(hue: hue, saturation: 0.82, brightness: 0.96, alpha: 1).cgColor
        }
        settledPieces = strokeTool == .pen && !isArrow ? min(count, Int(settled / pieceLength)) : 0
    }

    /// Paints a finished line into the canvas and drops its layer.
    private func bake(_ s: CAShapeLayer) {
        guard let host = layer.superlayer, let ctx = canvas(for: host.bounds), let canvas = canvas, let path = s.path else {
            freeze(s)
            recordAdded(s)
            return
        }
        let pad = s.lineWidth / 2 + 12
        let area = path.boundingBoxOfPath.insetBy(dx: -pad, dy: -pad)
        let before = patch(of: area)
        defer {
            let after = patch(of: area)
            record(undo: { [weak self] in self?.restore(before, in: area, ctx: ctx, canvas: canvas) },
                   redo: { [weak self] in self?.restore(after, in: area, ctx: ctx, canvas: canvas) })
        }
        let shadow = s.shadowOpacity > 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        s.shadowOpacity = 0
        ctx.saveGState()
        if shadow {
            // Shadow offsets are in pixels, not points.
            ctx.setShadow(offset: CGSize(width: scale, height: -1.5 * scale), blur: 3 * scale,
                          color: NSColor(white: 0, alpha: 0.18).cgColor)
        }
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        s.render(in: ctx)
        ctx.endTransparencyLayer()
        ctx.restoreGState()
        canvas.contents = ctx.makeImage()
        s.removeFromSuperlayer()
        CATransaction.commit()
    }

    /// A copy of the canvas's pixels in `rect`, for Undo. Copied into a picture of its own, so it
    /// doesn't keep the whole canvas alive.
    private func patch(of rect: CGRect) -> (rect: CGRect, image: CGImage?)? {
        guard let ctx = canvasContext, let full = ctx.makeImage() else {
            return nil
        }
        let size = CGSize(width: CGFloat(ctx.width) / scale, height: CGFloat(ctx.height) / scale)
        let r = rect.integral.intersection(CGRect(origin: .zero, size: size))
        guard !r.isEmpty else {
            return nil
        }
        // The picture's rows run from the top, the canvas's from the bottom.
        let px = CGRect(x: r.minX * scale, y: (size.height - r.maxY) * scale, width: r.width * scale, height: r.height * scale)
        guard let cropped = full.cropping(to: px), let space = CGColorSpace(name: CGColorSpace.sRGB),
              let copy = CGContext(data: nil, width: cropped.width, height: cropped.height, bitsPerComponent: 8,
                                   bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return (r, nil)
        }
        copy.draw(cropped, in: CGRect(x: 0, y: 0, width: cropped.width, height: cropped.height))
        return (r, copy.makeImage())
    }

    private func restore(_ patch: (rect: CGRect, image: CGImage?)?, in area: CGRect, ctx: CGContext, canvas: CALayer) {
        guard let patch = patch else {
            return
        }
        ctx.saveGState()
        ctx.setBlendMode(.copy)
        if let image = patch.image {
            ctx.draw(image, in: patch.rect)
        } else {
            ctx.clear(patch.rect)
        }
        ctx.restoreGState()
        canvas.contents = ctx.makeImage()
    }

    /// The canvas's drawing context, made or resized to cover `bounds`.
    private func canvas(for bounds: CGRect) -> CGContext? {
        let w = Int((bounds.width * scale).rounded(.up))
        let h = Int((bounds.height * scale).rounded(.up))
        if let ctx = canvasContext, ctx.width == w, ctx.height == h, canvas?.superlayer != nil {
            return ctx
        }
        guard w > 0, h > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        if canvas?.superlayer != nil, let old = canvasContext?.makeImage() {
            ctx.draw(old, in: CGRect(x: 0, y: 0, width: old.width, height: old.height))
        }
        ctx.scaleBy(x: scale, y: scale)
        let c = canvas?.superlayer != nil ? canvas! : CALayer()
        c.frame = bounds
        c.contentsScale = scale
        if c.superlayer == nil {
            layer.insertSublayer(c, at: 0)
        }
        canvas = c
        canvasContext = ctx
        return ctx
    }

    private func beginErase(at point: CGPoint, width: CGFloat) {
        let bounds = layer.superlayer?.bounds ?? CGRect(x: 0, y: 0, width: 8000, height: 8000)
        eraseWidth = max(26, width * 7)
        erasePath = CGMutablePath()
        erasePath.move(to: point)
        erasePath.addLine(to: point)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let group = CALayer()
        group.frame = bounds
        eraseGroup = group
        for old in layer.sublayers ?? [] {
            old.removeFromSuperlayer()
            group.addSublayer(old)
        }
        let mask = CAShapeLayer()
        mask.frame = bounds
        mask.fillColor = NSColor.black.cgColor
        group.mask = mask
        layer.addSublayer(group)
        let ring = CAShapeLayer()
        ring.fillColor = NSColor(white: 1, alpha: 0.15).cgColor
        ring.strokeColor = NSColor(white: 1, alpha: 0.9).cgColor
        ring.lineWidth = 1.5
        ring.shadowColor = NSColor.black.cgColor
        ring.shadowOpacity = 0.5
        ring.shadowRadius = 1.5
        ring.shadowOffset = .zero
        ring.path = CGPath(ellipseIn: CGRect(x: -eraseWidth / 2, y: -eraseWidth / 2, width: eraseWidth, height: eraseWidth), transform: nil)
        layer.addSublayer(ring)
        CATransaction.commit()
        eraseMask = mask
        eraseRing = ring
        updateErase(at: point)
    }

    private func updateErase(at point: CGPoint) {
        guard let mask = eraseMask else {
            return
        }
        let rubbed = erasePath.copy(strokingWithWidth: eraseWidth, lineCap: .round, lineJoin: .round, miterLimit: 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.path = CGPath(rect: mask.bounds, transform: nil).subtracting(rubbed)
        eraseRing?.position = point
        CATransaction.commit()
    }

    /// Makes the erase final: rubs it out of the canvas, gives other ink a mask of its own, and takes
    /// everything out of the eraser's group again.
    private func finishErase() {
        let rubbed = erasePath.copy(strokingWithWidth: eraseWidth, lineCap: .round, lineJoin: .round, miterLimit: 1)
        let area = rubbed.boundingBoxOfPath
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        eraseMask = nil
        eraseRing?.removeFromSuperlayer()
        eraseRing = nil
        guard let group = eraseGroup else {
            return
        }
        eraseGroup = nil
        let inkBounds = group.frame
        var undos: [() -> Void] = []
        var redos: [() -> Void] = []
        for sub in group.sublayers ?? [] {
            sub.removeFromSuperlayer()
            layer.insertSublayer(sub, below: group)
            if sub === canvas, let ctx = canvasContext {
                let before = patch(of: area)
                ctx.saveGState()
                ctx.setBlendMode(.clear)
                ctx.addPath(rubbed)
                ctx.fillPath()
                ctx.restoreGState()
                sub.contents = ctx.makeImage()
                let after = patch(of: area)
                undos.append { [weak self] in self?.restore(before, in: area, ctx: ctx, canvas: sub) }
                redos.append { [weak self] in self?.restore(after, in: area, ctx: ctx, canvas: sub) }
                continue
            }
            let box = sub.bounds.isEmpty ? ((sub as? CAShapeLayer)?.path?.boundingBoxOfPath ?? .null) : sub.frame
            if box.insetBy(dx: -40, dy: -40).intersects(area) {
                let change = cutOut(rubbed, from: sub, inkBounds: inkBounds)
                undos.append(change.undo)
                redos.append(change.redo)
            }
        }
        group.removeFromSuperlayer()
        if !undos.isEmpty {
            record(undo: { undos.forEach { $0() } }, redo: { redos.forEach { $0() } })
        }
    }

    /// Masks `rubbed`, in the ink layer's coordinates, out of `l`. The mask moves with the layer.
    private func cutOut(_ rubbed: CGPath, from l: CALayer, inkBounds: CGRect) -> (undo: () -> Void, redo: () -> Void) {
        let old = l.mask as? CAShapeLayer
        let oldPath = old?.path
        let mask: CAShapeLayer
        if let m = l.mask as? CAShapeLayer, m.path != nil {
            mask = m
        } else {
            mask = CAShapeLayer()
            mask.fillColor = NSColor.black.cgColor
            mask.frame = l.convert(inkBounds, from: layer)
            mask.path = CGPath(rect: CGRect(origin: .zero, size: inkBounds.size), transform: nil)
            l.mask = mask
        }
        let o = l.convert(CGPoint.zero, from: layer)
        var t = CGAffineTransform(translationX: o.x - mask.frame.minX, y: o.y - mask.frame.minY)
        if let local = rubbed.copy(using: &t), let path = mask.path {
            mask.path = path.subtracting(local)
        }
        let newPath = mask.path
        return ({
            if let old = old, oldPath != nil {
                old.path = oldPath
                l.mask = old
            } else {
                l.mask = nil
            }
        }, {
            mask.path = newPath
            l.mask = mask
        })
    }

    // MARK: Text

    /// The text under `point`, topmost first, looking inside eraser groups too.
    func text(at point: CGPoint) -> CATextLayer? {
        func search(_ l: CALayer) -> CATextLayer? {
            for sub in (l.sublayers ?? []).reversed() where !sub.isHidden {
                if let t = sub as? CATextLayer, t.name != Ink.stampLabel, t.frame.insetBy(dx: -6, dy: -6).contains(point) {
                    return t
                }
                if !(sub is CATextLayer), sub !== selectionBox, let found = search(sub) {
                    return found
                }
            }
            return nil
        }
        return search(layer)
    }

    /// Shows a dashed box and a resize handle around `text`, or removes them for nil.
    func select(_ text: CATextLayer?) {
        selected = text
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let t = text, t.superlayer != nil else {
            selectionBox?.removeFromSuperlayer()
            selectionBox = nil
            selected = nil
            return
        }
        let box = selectionBox ?? {
            let b = CAShapeLayer()
            b.fillColor = nil
            b.strokeColor = NSColor(white: 1, alpha: 0.9).cgColor
            b.lineWidth = 1.5
            b.lineDashPattern = [5, 3]
            b.shadowColor = NSColor.black.cgColor
            b.shadowOpacity = 0.6
            b.shadowRadius = 1.5
            b.shadowOffset = .zero
            let handle = CAShapeLayer()
            handle.fillColor = NSColor.white.cgColor
            handle.strokeColor = NSColor(white: 0, alpha: 0.35).cgColor
            handle.lineWidth = 1
            b.addSublayer(handle)
            return b
        }()
        selectionBox = box
        if box.superlayer == nil {
            layer.addSublayer(box)
        }
        let r = t.frame.insetBy(dx: -4, dy: -3)
        box.path = CGPath(rect: r, transform: nil)
        let h = Ink.handle
        (box.sublayers?.first as? CAShapeLayer)?.path = CGPath(
            roundedRect: CGRect(x: r.maxX - h / 2, y: r.minY - h / 2, width: h, height: h),
            cornerWidth: 2, cornerHeight: 2, transform: nil)
    }

    /// Whether a drag from `point` would move or resize text.
    func grabsText(at point: CGPoint) -> Bool {
        text(at: point) != nil || selected.map { handleHit($0, point) } == true
    }

    private func beginTextDrag(at point: CGPoint) {
        guard let t = text(at: point) ?? selected.flatMap({ handleHit($0, point) ? $0 : nil }),
              let string = t.string as? NSAttributedString else {
            select(nil)
            return
        }
        select(t)
        textDrag = TextDrag(layer: t, resizing: handleHit(t, point), startFrame: t.frame, startPoint: point, text: string)
    }

    private func handleHit(_ t: CATextLayer, _ p: CGPoint) -> Bool {
        let corner = CGPoint(x: t.frame.maxX + 4, y: t.frame.minY - 3)
        return hypot(p.x - corner.x, p.y - corner.y) < 14
    }

    private func moveText(_ drag: TextDrag, to point: CGPoint) {
        let dx = point.x - drag.startPoint.x
        let dy = point.y - drag.startPoint.y
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if drag.resizing {
            // Keeps the top left corner still and scales the type with the drag.
            let f = max(0.3, min(6, (drag.startFrame.width + dx) / max(1, drag.startFrame.width)))
            drag.layer.string = Ink.scaled(drag.text, by: f)
            let size = CGSize(width: drag.startFrame.width * f, height: drag.startFrame.height * f)
            drag.layer.frame = CGRect(x: drag.startFrame.minX, y: drag.startFrame.maxY - size.height,
                                      width: size.width, height: size.height).integral
        } else {
            drag.layer.frame = drag.startFrame.offsetBy(dx: dx, dy: dy)
        }
        CATransaction.commit()
        select(drag.layer)
    }

    private static func scaled(_ text: NSAttributedString, by factor: CGFloat) -> NSAttributedString {
        let out = NSMutableAttributedString(attributedString: text)
        out.enumerateAttribute(.font, in: NSRange(location: 0, length: out.length)) { value, range, _ in
            if let font = value as? NSFont, let bigger = NSFont(descriptor: font.fontDescriptor, size: font.pointSize * factor) {
                out.addAttribute(.font, value: bigger, range: range)
            }
        }
        return out
    }

    /// Hides `text` while it's edited; `placed` removes it for good, otherwise it comes back.
    func hideForEditing(_ text: CATextLayer) {
        select(nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        text.isHidden = true
        CATransaction.commit()
    }

    func finishEditing(_ text: CATextLayer, placed: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if placed, let host = text.superlayer {
            text.removeFromSuperlayer()
            text.isHidden = false
            record(undo: { host.addSublayer(text) }, redo: { text.removeFromSuperlayer() })
        } else if placed {
            text.removeFromSuperlayer()
        } else {
            text.isHidden = false
        }
        CATransaction.commit()
    }

    /// Places finished text from the text tool, `frame` being where it was typed. It fades like lines do.
    @discardableResult
    func addText(_ text: NSAttributedString, in frame: CGRect) -> CATextLayer {
        let t = CATextLayer()
        t.string = text
        t.contentsScale = scale
        t.frame = frame.integral
        t.shadowColor = NSColor.black.cgColor
        t.shadowOpacity = 0.25
        t.shadowRadius = 1.5
        t.shadowOffset = CGSize(width: 1, height: -1.5)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.addSublayer(t)
        CATransaction.commit()
        recordAdded(t)
        switch Preferences.fade {
        case .keep:
            break
        case .after(let seconds):
            fade(t, after: max(0.5, seconds), over: fadeDuration)
        case .trail:
            // Text has no line to trail along, so it stays a little longer, then fades.
            fade(t, after: trailDelay + 1.5, over: fadeDuration)
        }
        return t
    }

    private func smoothPath(_ first: CGPoint) -> CGMutablePath {
        let path = CGMutablePath()
        path.move(to: first)
        if points.count == 1 {
            path.addLine(to: first)
        }
        for i in 1..<max(1, points.count) {
            let p = points[i]
            let prev = points[i - 1]
            let mid = CGPoint(x: (prev.x + p.x) / 2, y: (prev.y + p.y) / 2)
            path.addQuadCurve(to: mid, control: prev)
        }
        if points.count > 1, let last = points.last {
            path.addLine(to: last)
        }
        return path
    }

    private func straightPath(_ first: CGPoint) -> CGMutablePath {
        let path = CGMutablePath()
        path.move(to: first)
        path.addLine(to: points.last ?? first)
        return path
    }

    // Aims the head along the line.
    private func addHead(to path: CGMutablePath, size: CGFloat) {
        guard let end = points.last, let back = points.first else {
            return
        }
        let length = hypot(end.x - back.x, end.y - back.y)
        guard length > 1 else {
            return
        }
        let head = min(size, length * 0.8)
        let angle = atan2(end.y - back.y, end.x - back.x)
        let spread = CGFloat.pi / 7
        for side: CGFloat in [-1, 1] {
            let a = angle + .pi + side * spread
            path.move(to: end)
            path.addLine(to: CGPoint(x: end.x + cos(a) * head, y: end.y + sin(a) * head))
        }
    }
}
