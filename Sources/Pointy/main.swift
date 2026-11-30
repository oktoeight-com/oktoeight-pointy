import AppKit
import ApplicationServices

/// The argument `offset` places after `flag`, if there is one.
func argument(after flag: String, _ offset: Int = 1) -> String? {
    let arguments = CommandLine.arguments
    guard let i = arguments.firstIndex(of: flag), arguments.indices.contains(i + offset) else {
        return nil
    }
    return arguments[i + offset]
}

/// Saves a test mode's image as a PNG.
func writePNG(_ image: NSBitmapImageRep?, to path: String) {
    guard let data = image?.representation(using: .png, properties: [:]) else {
        return
    }
    try? data.write(to: URL(fileURLWithPath: path))
    print("rendered \(path)")
}

if CommandLine.arguments.contains("--render-test") {
    RenderTest.run(outPath: argument(after: "--render-test") ?? "/tmp/armtest.png")
    exit(0)
}

if CommandLine.arguments.contains("--demo-shots") {
    MainActor.assumeIsolated { DemoShots.run(folder: argument(after: "--demo-shots") ?? "/tmp/pointy-shots") }
    exit(0)
}

if CommandLine.arguments.contains("--ax-status") {
    let out = argument(after: "--ax-status") ?? "/tmp/pointy-ax.txt"
    let mask: CGEventMask = 1 << CGEventType.leftMouseDown.rawValue
    let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                eventsOfInterest: mask, callback: { _, _, e, _ in Unmanaged.passUnretained(e) }, userInfo: nil)
    let text = "trusted=\(AXIsProcessTrusted()) tap=\(tap != nil) bundle=\(Bundle.main.bundlePath)\n"
    try? text.write(toFile: out, atomically: true, encoding: .utf8)
    exit(0)
}

// Draws sample text at 1x and shows it as the loupe magnifies it: plainly stretched on the left, as the
// loupe draws it on the right (through an IOSurface, as on screen).
if CommandLine.arguments.contains("--loupe-test") {
    let out = argument(after: "--loupe-test") ?? "/tmp/loupe.png"
    let m = CGFloat(argument(after: "--loupe-test", 2).flatMap(Double.init) ?? 2)
    let w = 400, h = 200
    let ctx = CGContext.rgba(width: w, height: h)!
    ctx.setFillColor(CGColor(gray: 0.13, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    for (i, size) in [11.0, 13.0, 15.0, 20.0].enumerated() {
        NSAttributedString(string: "Andrew Morrison 9:20 AM – Pointy 0.2.0", attributes: [
            .font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor(white: 0.92, alpha: 1),
        ]).draw(at: CGPoint(x: 8, y: 160 - CGFloat(i) * 40))
    }
    let source = CIImage(cgImage: ctx.makeImage()!)
    let side: CGFloat = 300
    let centre = CGPoint(x: 120, y: 110)
    let imaging = CIContext()
    let stretched = source.cropped(to: CGRect(x: centre.x - side / m / 2, y: centre.y - side / m / 2, width: side / m, height: side / m))
        .transformed(by: CGAffineTransform(translationX: -(centre.x - side / m / 2), y: -(centre.y - side / m / 2)))
        .transformed(by: CGAffineTransform(scaleX: m, y: m))
    let lens = Loupe.lensImage(source, centre: centre, diameter: side, magnification: m)
    let surface = IOSurfaceCreate([kIOSurfaceWidth: Int(side), kIOSurfaceHeight: Int(side), kIOSurfaceBytesPerElement: 4,
                                   kIOSurfacePixelFormat: kCVPixelFormatType_32BGRA] as [CFString: Any] as CFDictionary)!
    _ = try? imaging.startTask(toRender: lens, to: CIRenderDestination(ioSurface: surface)).waitUntilCompleted()
    let back = CIImage(ioSurface: surface)
    let sheet = stretched.composited(over: back.transformed(by: CGAffineTransform(translationX: side + 10, y: 0)))
    let image = imaging.createCGImage(sheet, from: CGRect(x: 0, y: 0, width: 2 * side + 10, height: side))
    writePNG(image.map { NSBitmapImageRep(cgImage: $0) }, to: out)
    exit(0)
}

if CommandLine.arguments.contains("--toolbar-test") {
    _ = NSApplication.shared
    let bar = Toolbar()
    bar.select(.lavender)
    bar.select(InkTool.pen)
    bar.setNeedsPermission(CommandLine.arguments.contains("--needs-permission"))
    let out = argument(after: "--toolbar-test") ?? "/tmp/toolbar.png"
    writePNG(bar.snapshot(.bar), to: out)
    if CommandLine.arguments.contains("--hint") {
        bar.showHint([("Click", "to tap"), ("Drag", "to draw"), ("Hold ⌥", "to click for real"), ("Esc", "to exit")], for: 10)
        writePNG(bar.snapshot(.hint), to: out.replacingOccurrences(of: ".png", with: "-hint.png"))
    }
    if CommandLine.arguments.contains("--ink") {
        writePNG(bar.snapshot(.inkTray), to: out.replacingOccurrences(of: ".png", with: "-ink.png"))
    }
    if CommandLine.arguments.contains("--fade") {
        writePNG(bar.snapshot(.fadeTray), to: out.replacingOccurrences(of: ".png", with: "-fade.png"))
    }
    if CommandLine.arguments.contains("--tip") {
        writePNG(bar.snapshot(.tip), to: out.replacingOccurrences(of: ".png", with: "-tip.png"))
        for i in 0..<4 {
            writePNG(bar.snapshot(.tipAfter(i)), to: out.replacingOccurrences(of: ".png", with: "-tip\(i).png"))
        }
    }
    if CommandLine.arguments.contains("--shapes") {
        writePNG(bar.snapshot(.shapeTray), to: out.replacingOccurrences(of: ".png", with: "-shapes.png"))
    }
    if CommandLine.arguments.contains("--whiteboard") {
        bar.setWhiteboard(.glass)
        writePNG(bar.snapshot(.whiteboardTray), to: out.replacingOccurrences(of: ".png", with: "-whiteboard.png"))
    }
    if CommandLine.arguments.contains("--hands") {
        writePNG(bar.snapshot(.handsTray), to: out.replacingOccurrences(of: ".png", with: "-hands.png"))
    }
    exit(0)
}

// Prints the labels of sample shortcuts on the current keyboard layout, and renders the pill showing the last few.
if CommandLine.arguments.contains("--keystroke-test") {
    _ = NSApplication.shared
    let strokes: [Keystroke] = [
        .key(code: 40, flags: .maskCommand, isRepeat: false),                          // ⌘K
        .key(code: 4, flags: [.maskControl, .maskAlternate], isRepeat: false),         // ⌃⌥H
        .key(code: 6, flags: [.maskCommand, .maskShift], isRepeat: false),             // ⇧⌘Z
        .key(code: 27, flags: .maskCommand, isRepeat: false),                          // ⌘ and the key left of =
        .key(code: 49, flags: .maskCommand, isRepeat: false),                          // ⌘ Space
        .key(code: 53, flags: [], isRepeat: false),                                    // Esc
        .key(code: 123, flags: [.maskAlternate, .maskShift], isRepeat: false),         // ⌥⇧←
        .key(code: 116, flags: .maskAlternate, isRepeat: false),                       // ⌥ Page Up
        .key(code: 120, flags: .maskControl, isRepeat: false),                         // ⌃F2
        .key(code: 0, flags: [], isRepeat: false),                                     // a: typing, hidden
        .key(code: 0, flags: .maskShift, isRepeat: false),                             // A: typing, hidden
        .key(code: 19, flags: .maskAlternate, isRepeat: false),                        // ⌥2 (@ in Norwegian): typing, hidden
        .key(code: 49, flags: .maskAlternate, isRepeat: false),                        // ⌥ Space: typing, hidden
        .click(right: false, flags: .maskControl),                                     // ⌃ Click
        .click(right: false, flags: [.maskCommand, .maskShift]),                       // ⇧⌘ Click
        .click(right: true, flags: .maskAlternate),                                    // ⌥ Right Click
        .click(right: false, flags: []),                                               // plain click: hidden
    ]
    for stroke in strokes {
        print(stroke.label ?? "(hidden)")
    }
    let display = KeystrokeDisplay()
    let out = argument(after: "--keystroke-test") ?? "/tmp/keystrokes.png"
    writePNG(display.snapshot([strokes[0], strokes[2], strokes[2], strokes[2], strokes[13]]), to: out)
    exit(0)
}

// Prints the highlighter's lines of text between two points, given top-left screen coordinates.
if CommandLine.arguments.contains("--text-lines-test") {
    let n = (1...4).compactMap { argument(after: "--text-lines-test", $0).flatMap(Double.init) }
    if n.count == 4 {
        let t0 = Date()
        let lines = TextLines.lines(from: CGPoint(x: n[0], y: n[1]), to: CGPoint(x: n[2], y: n[3]), skipping: getpid())
        print("\(Int(Date().timeIntervalSince(t0) * 1000)) ms: \(lines.map { $0.map { "\($0.integral)" }.joined(separator: "\n") } ?? "no text")")
    }
    exit(0)
}

if CommandLine.arguments.contains("--settings-test") {
    _ = NSApplication.shared
    let section = argument(after: "--settings-test", 2).flatMap(SettingsSection.init(rawValue:)) ?? .general
    let settings = SettingsWindow()
    if let image = settings.snapshot(section, dark: ProcessInfo.processInfo.environment["POINTY_DARK"] != nil) {
        writePNG(NSBitmapImageRep(cgImage: image), to: argument(after: "--settings-test") ?? "/tmp/settings.png")
    }
    exit(0)
}

if CommandLine.arguments.contains("--welcome-test") {
    _ = NSApplication.shared
    let welcome = WelcomeWindow()
    welcome.simulateUntrusted = CommandLine.arguments.contains("--untrusted")
    writePNG(welcome.snapshot(), to: argument(after: "--welcome-test") ?? "/tmp/welcome.png")
    exit(0)
}

if let input = argument(after: "--make-hand"), let output = argument(after: "--make-hand", 2) {
    do {
        let made = try HandMaker.make(from: URL(fileURLWithPath: input))
        try HandMaker.write(made.image, to: URL(fileURLWithPath: output))
        print(String(format: "ok %06X", made.ink))
    } catch let problem as HandMaker.Problem {
        print("rejected: \(problem.message)")
        exit(1)
    } catch {
        print("failed: \(error)")
        exit(1)
    }
    exit(0)
}

if CommandLine.arguments.contains("--e2e-test") {
    E2ETest.run()
    exit(0)
}

if CommandLine.arguments.contains("--click-test") {
    E2ETest.runClickTest()
    exit(0)
}

TinyHandMigration.runOnce()

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
