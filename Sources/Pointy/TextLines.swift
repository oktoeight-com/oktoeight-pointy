import AppKit
import ApplicationServices

/// Reads where text sits on screen through Accessibility, so the highlighter can mark words and whole
/// lines the way a text selection does. It works in native apps and in Chromium-based ones (Chrome,
/// Electron apps), which report the bounds of each character. Points and rectangles are in global
/// screen coordinates with the origin at the top left, as Accessibility uses them.
enum TextLines {
    private static let textRoles: Set<String> = ["AXStaticText", "AXTextArea", "AXTextField"]
    /// Longer texts are skipped rather than measured character by character.
    private static let maxChars = 6000
    /// Bounds the walk through an app's element tree between the two ends of the drag.
    private static let maxVisits = 4000
    private static var enabledApps = Set<pid_t>()

    /// One rectangle per line of the text between `start` and `end`, or nil when there's no readable
    /// text under both points. Slow apps can take tens of milliseconds, so call it off the main thread.
    static func lines(from start: CGPoint, to end: CGPoint, skipping ownPid: pid_t) -> [CGRect]? {
        // Ends that land beside the text, past the end of a line or before its start, take the nearest
        // text on that line, the way a text selection does.
        let startLeft = start.x > end.x && abs(start.y - end.y) < 4
        guard let a = textElement(near: start, lookLeft: startLeft, skipping: ownPid),
              let b = textElement(near: end, lookLeft: !startLeft, skipping: ownPid) else {
            return nil
        }
        let elements: [AXUIElement]
        var (from, to) = (start, end)
        if CFEqual(a, b) {
            elements = [a]
        } else {
            guard let span = textElements(between: a, and: b, top: min(start.y, end.y), bottom: max(start.y, end.y)) else {
                return nil
            }
            elements = span.elements
            if span.reversed {
                swap(&from, &to)
            }
        }

        var picked: [CGRect] = []
        for (i, element) in elements.enumerated() {
            guard let chars = charRects(element) else {
                return nil
            }
            var lo = 0
            var hi = chars.count - 1
            if i == 0 {
                lo = index(in: chars, at: from, isStart: true)
            }
            if i == elements.count - 1 {
                hi = index(in: chars, at: to, isStart: false)
            }
            if elements.count == 1 && lo > hi {
                (lo, hi) = (index(in: chars, at: to, isStart: true), index(in: chars, at: from, isStart: false))
            }
            if lo <= hi {
                picked += chars[lo...hi].filter { $0.width > 0.5 && $0.height > 0.5 }
            }
        }
        let merged = mergeLines(picked)
        return merged.isEmpty ? nil : merged
    }

    // MARK: Finding the elements

    /// The text element under `point`, or else the nearest one on the same line within 600 points,
    /// looking left or right.
    private static func textElement(near point: CGPoint, lookLeft: Bool, skipping ownPid: pid_t) -> AXUIElement? {
        for step in 0...50 {
            let x = point.x + CGFloat(step) * (lookLeft ? -12 : 12)
            if let e = textElement(at: CGPoint(x: x, y: point.y), skipping: ownPid) {
                return e
            }
        }
        return nil
    }

    /// The text element under `point`. The system-wide hit test skips click-through windows, such as
    /// Pointy's overlay. Between lines it often lands on the paragraph around the text, so look one or
    /// two levels into it.
    private static func textElement(at point: CGPoint, skipping ownPid: pid_t) -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.25)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success, var e = hit else {
            return nil
        }
        var pid: pid_t = 0
        AXUIElementGetPid(e, &pid)
        guard pid != ownPid else {
            return nil
        }
        if !enabledApps.contains(pid) {
            // Electron apps build their accessibility tree only when asked to, so ask and look again.
            enabledApps.insert(pid)
            AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), "AXManualAccessibility" as CFString, kCFBooleanTrue)
            var again: AXUIElement?
            if AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &again) == .success, let a = again {
                e = a
            }
        }
        if isText(e) {
            return e
        }
        var level = [e]
        for _ in 0..<2 {
            var next: [AXUIElement] = []
            for parent in level {
                for child in children(parent) {
                    guard let f = frame(child), f.insetBy(dx: -2, dy: -2).contains(point) else {
                        continue
                    }
                    if isText(child) {
                        return child
                    }
                    next.append(child)
                }
            }
            level = next
        }
        return nil
    }

    /// The text elements from `a` to `b` in reading order, found under their nearest shared ancestor.
    /// Branches that lie wholly above `top` or below `bottom` are skipped.
    private static func textElements(between a: AXUIElement, and b: AXUIElement,
                                     top: CGFloat, bottom: CGFloat) -> (elements: [AXUIElement], reversed: Bool)? {
        let pathA = ancestors(of: a)
        let pathB = ancestors(of: b)
        var shared: AXUIElement?
        for (x, y) in zip(pathA, pathB) {
            guard CFEqual(x, y) else {
                break
            }
            shared = x
        }
        guard let root = shared else {
            return nil
        }
        var found: [AXUIElement] = []
        var visits = 0
        func walk(_ e: AXUIElement) {
            visits += 1
            guard visits < maxVisits else {
                return
            }
            if let f = frame(e), f.height > 0, f.maxY < top - 40 || f.minY > bottom + 40 {
                return
            }
            if isText(e) {
                found.append(e)
                return
            }
            children(e).forEach(walk)
        }
        walk(root)
        guard let ia = found.firstIndex(where: { CFEqual($0, a) }),
              let ib = found.firstIndex(where: { CFEqual($0, b) }) else {
            return nil
        }
        return (Array(found[min(ia, ib)...max(ia, ib)]), ib < ia)
    }

    /// From the app down to `e`.
    private static func ancestors(of e: AXUIElement) -> [AXUIElement] {
        var path = [e]
        var current = e
        for _ in 0..<80 {
            guard let parent = value(current, "AXParent") else {
                break
            }
            let p = parent as! AXUIElement
            path.append(p)
            current = p
        }
        return path.reversed()
    }

    // MARK: Measuring characters

    private static func charRects(_ e: AXUIElement) -> [CGRect]? {
        // Chromium reports 0 characters for static text, so take the longer of that and the value's length.
        let count = max((value(e, "AXNumberOfCharacters") as? Int) ?? 0, (value(e, "AXValue") as? String)?.utf16.count ?? 0)
        guard count > 0, count <= maxChars else {
            return nil
        }
        var rects: [CGRect] = []
        rects.reserveCapacity(count)
        for i in 0..<count {
            var range = CFRange(location: i, length: 1)
            var out: CFTypeRef?
            var r = CGRect.zero
            if let param = AXValueCreate(.cfRange, &range),
               AXUIElementCopyParameterizedAttributeValue(e, "AXBoundsForRange" as CFString, param, &out) == .success,
               let v = out {
                AXValueGetValue(v as! AXValue, .cgRect, &r)
            }
            rects.append(r)
        }
        return rects.contains { $0.width > 0 } ? rects : nil
    }

    /// The character at `p`. Past the end of a line it's the line's last character; in the gap above
    /// or below text, the start takes the next character and the end the previous one.
    private static func index(in chars: [CGRect], at p: CGPoint, isStart: Bool) -> Int {
        // A drag wobbles a little up and down, so a point within most of a line height of a line counts
        // as on it. Otherwise a first movement into the gap below a line would mark to its end.
        let visible = chars.indices.filter { chars[$0].height > 0 }
        let nearest = visible.min { abs(chars[$0].midY - p.y) < abs(chars[$1].midY - p.y) }
        var onLine: [Int] = []
        if let n = nearest, abs(chars[n].midY - p.y) <= chars[n].height * 0.9 {
            onLine = visible.filter { abs(chars[$0].midY - chars[n].midY) < chars[n].height / 2 }
        }
        if let first = onLine.first {
            if isStart {
                return onLine.first { chars[$0].maxX > p.x } ?? (onLine.last ?? first)
            }
            return onLine.last { chars[$0].minX < p.x } ?? first
        }
        if isStart {
            return chars.indices.first { chars[$0].height > 0 && chars[$0].minY > p.y } ?? chars.count
        }
        return chars.indices.last { chars[$0].height > 0 && chars[$0].maxY < p.y } ?? -1
    }

    /// Joins characters that sit side by side on a line into one rectangle. Text at the same height in
    /// another column stays separate.
    private static func mergeLines(_ rects: [CGRect]) -> [CGRect] {
        var lines: [CGRect] = []
        for r in rects {
            if let last = lines.last, abs(last.midY - r.midY) < min(last.height, r.height) / 2,
               r.minX <= last.maxX + max(last.height, r.height), r.maxX >= last.minX - 1 {
                lines[lines.count - 1] = last.union(r)
            } else {
                lines.append(r)
            }
        }
        return lines
    }

    // MARK: Accessibility helpers

    private static func isText(_ e: AXUIElement) -> Bool {
        (value(e, "AXRole") as? String).map(textRoles.contains) ?? false
    }

    private static func children(_ e: AXUIElement) -> [AXUIElement] {
        (value(e, "AXChildren") as? [AXUIElement]) ?? []
    }

    private static func frame(_ e: AXUIElement) -> CGRect? {
        guard let p = value(e, "AXPosition"), let s = value(e, "AXSize") else {
            return nil
        }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &origin), AXValueGetValue(s as! AXValue, .cgSize, &size) else {
            return nil
        }
        return CGRect(origin: origin, size: size)
    }

    private static func value(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var out: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &out) == .success ? out : nil
    }
}
