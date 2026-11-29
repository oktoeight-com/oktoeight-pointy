import AppKit

extension NSWindow {
    /// When a full-screen Space closes, macOS keeps a hidden window that can join all
    /// Spaces only on the current Space, and showing it again does not undo that.
    /// Removing the behavior, committing it, and adding it back restores every Space.
    func rejoinAllSpaces() {
        guard collectionBehavior.contains(.canJoinAllSpaces) else {
            return
        }
        collectionBehavior.remove(.canJoinAllSpaces)
        CATransaction.flush()
        collectionBehavior.insert(.canJoinAllSpaces)
    }
}

extension NSView {
    func removeFocusRings() {
        focusRingType = .none
        subviews.forEach { $0.removeFocusRings() }
    }

    /// Adds `view` as a subview pinned to all four edges.
    func addFilling(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: leadingAnchor),
            view.trailingAnchor.constraint(equalTo: trailingAnchor),
            view.topAnchor.constraint(equalTo: topAnchor),
            view.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
}

extension NSVisualEffectView {
    static func darkGlass(radius: CGFloat) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: .vibrantDark)
        view.roundCorners(radius)
        let tint = NSView()
        tint.wantsLayer = true
        tint.layer?.backgroundColor = NSColor(white: 0.07, alpha: 0.62).cgColor
        tint.layer?.cornerRadius = radius
        tint.layer?.borderWidth = 1
        tint.layer?.borderColor = NSColor(white: 1, alpha: 0.12).cgColor
        view.addFilling(tint)
        return view
    }

    func roundCorners(_ radius: CGFloat) {
        let side = radius * 2 + 1
        let mask = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        mask.resizingMode = .stretch
        maskImage = mask
    }
}

extension CGContext {
    /// An 8-bit premultiplied RGBA bitmap, in sRGB unless `space` is given. Over `data`, rows are `width * 4` bytes.
    static func rgba(width: Int, height: Int, space: CGColorSpace? = nil, data: UnsafeMutableRawPointer? = nil) -> CGContext? {
        CGContext(data: data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: data == nil ? 0 : width * 4,
                  space: space ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }
}

extension Bundle {
    /// Where a bundled file can be, best first: in the app bundle, else next to the executable or in
    /// the repository's `assets` folder, for the test modes run from a build folder.
    static func resourceURLs(_ name: String, _ ext: String, assets: String = "assets") -> [URL] {
        let exeDir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        let file = "\(name).\(ext)"
        return [
            Bundle.main.url(forResource: name, withExtension: ext),
            exeDir.appendingPathComponent(file),
            exeDir.appendingPathComponent("\(assets)/\(file)"),
            URL(fileURLWithPath: "\(assets)/\(file)"),
        ].compactMap { $0 }
    }
}

extension NSWorkspace {
    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            open(url)
        }
    }
}

extension NSImage {
    /// Pointy's icon from the asset catalog, or the process's icon when it runs outside the app bundle.
    static var appIcon: NSImage? {
        NSImage(named: "AppIcon") ?? NSApp.applicationIconImage
    }
}
