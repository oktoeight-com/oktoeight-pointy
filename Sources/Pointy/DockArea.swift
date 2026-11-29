import AppKit

/// The Dock's frame, read through Accessibility off the main thread at most once a second.
enum DockArea {
    private static let lock = NSLock()
    private static var frame: CGRect = .null
    private static var lastRead = Date.distantPast
    private static var reading = false
    private static let queue = DispatchQueue(label: "Pointy.dock-area", qos: .utility)

    static func contains(_ cgPoint: CGPoint) -> Bool {
        let (known, refresh) = lock.withLock { () -> (CGRect, Bool) in
            let due = !reading && Date().timeIntervalSince(lastRead) > 1
            if due {
                reading = true
                lastRead = Date()
            }
            return (frame, due)
        }
        if refresh {
            queue.async {
                let fresh = read()
                lock.withLock {
                    frame = fresh
                    reading = false
                }
            }
        }
        return known.insetBy(dx: -8, dy: -8).contains(cgPoint)
    }

    private static func read() -> CGRect {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else {
            return .null
        }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.25)
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXChildrenAttribute as CFString, &children) == .success,
              let list = (children as? [AXUIElement])?.first else {
            return .null
        }
        var pos: CFTypeRef?
        var size: CFTypeRef?
        AXUIElementCopyAttributeValue(list, kAXPositionAttribute as CFString, &pos)
        AXUIElementCopyAttributeValue(list, kAXSizeAttribute as CFString, &size)
        var origin = CGPoint.zero
        var extent = CGSize.zero
        if let pos = pos, CFGetTypeID(pos) == AXValueGetTypeID() {
            AXValueGetValue(pos as! AXValue, .cgPoint, &origin)
        }
        if let size = size, CFGetTypeID(size) == AXValueGetTypeID() {
            AXValueGetValue(size as! AXValue, .cgSize, &extent)
        }
        return extent == .zero ? .null : CGRect(origin: origin, size: extent)
    }
}
