import AppKit

enum RenderTest {
    static func run(outPath: String) {
        _ = NSApplication.shared

        let panel = CGSize(width: 420, height: 560)
        let styles = PointerStyle.allCases
        let target = CGPoint(x: panel.width - 230, y: 380)
        let w = Int(panel.width) * styles.count
        let h = Int(panel.height)

        guard let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            exit(3)
        }

        for (i, style) in styles.enumerated() {
            ctx.saveGState()
            ctx.translateBy(x: CGFloat(i) * panel.width, y: 0)
            ctx.setFillColor(CGColor(red: 0.93, green: 0.94, blue: 0.92, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: panel.width, height: panel.height))

            let view = ArmView(frame: NSRect(origin: .zero, size: panel))
            view.setStyle(style)
            let resting = ProcessInfo.processInfo.environment["POINTY_RESTING"] != nil
            if !resting {
                view.press()
                view.held = true
            }
            let center = CGPoint(x: target.x + 40, y: target.y - 8)
            let a0 = atan2(target.y - center.y, target.x - center.x)
            for k in 0...60 {
                let a = a0 + CGFloat(k) / 60 * 2 * .pi
                let p = CGPoint(x: center.x + 40 * cos(a), y: center.y + 32 * sin(a))
                if k == 0 {
                    view.ink.begin(at: p, width: view.inkWidth)
                } else {
                    view.ink.extend(to: p)
                }
            }
            // An arrow (⌘ held), rectangle or highlighter stroke wobbles in from the far corner and
            // should still come out straight. POINTY_TOOL picks rectangle or highlighter.
            let env = ProcessInfo.processInfo.environment
            if env["POINTY_ARROW"] != nil || env["POINTY_TOOL"] != nil {
                view.ink.clear()
                view.ink.rainbow = env["POINTY_RAINBOW"] != nil
                view.ink.tool = env["POINTY_TOOL"].flatMap { name in InkTool.allCases.first { "\($0)" == name } } ?? .pen
                view.ink.begin(at: CGPoint(x: 40, y: 120), width: view.inkWidth)
                for k in 1...40 {
                    let t = CGFloat(k) / 40
                    view.ink.extend(to: CGPoint(x: 40 + t * (target.x - 60), y: 120 + t * (target.y - 140) + 30 * sin(t * 9)))
                }
                view.ink.arrow = env["POINTY_ARROW"] != nil
                view.ink.even = env["POINTY_EVEN"] != nil
                // The eraser test draws a pen line first, then rubs across its middle.
                if view.ink.tool == .eraser {
                    view.ink.end()
                    view.ink.tool = .pen
                    view.ink.begin(at: CGPoint(x: 40, y: 120), width: view.inkWidth)
                    view.ink.extend(to: CGPoint(x: target.x - 20, y: target.y - 20))
                    view.ink.end()
                    view.ink.tool = .eraser
                    let mid = CGPoint(x: (40 + target.x) / 2, y: (120 + target.y) / 2)
                    view.ink.begin(at: CGPoint(x: mid.x - 30, y: mid.y + 30), width: view.inkWidth)
                    view.ink.extend(to: CGPoint(x: mid.x + 30, y: mid.y - 30))
                    view.ink.end()
                    view.ink.addText(NSAttributedString(string: "Pointy", attributes: [
                        .font: Preferences.textFont.font(size: 32), .foregroundColor: NSColor.systemPink,
                    ]), in: CGRect(x: 40, y: 40, width: 140, height: 44))
                    view.ink.tool = .text
                }
            }
            view.ink.extend(to: target)
            if env["POINTY_STAMPS"] != nil {
                for (k, p) in [CGPoint(x: 70, y: 470), CGPoint(x: 140, y: 430), CGPoint(x: 210, y: 470)].enumerated() {
                    view.ink.tool = k == 0 ? .stamp : view.ink.tool
                    view.ink.stamp(at: p, width: view.inkWidth)
                }
            }
            if env["POINTY_SPOT"] != nil {
                view.spotlightOn = true
            }
            // POINTY_END finishes the stroke, so with -fadeSeconds 0 it's painted into the canvas.
            if env["POINTY_END"] != nil {
                view.ink.end()
            }
            // POINTY_UNDO=n takes back the last n changes.
            for _ in 0..<(env["POINTY_UNDO"].flatMap { Int($0) } ?? 0) {
                view.ink.undo()
            }
            if resting {
                view.ink.clear()
            }
            view.aim(cursor: target)
            view.layer?.render(in: ctx)

            if ProcessInfo.processInfo.environment["POINTY_NO_MARKER"] == nil {
                ctx.setFillColor(CGColor(red: 0.95, green: 0.8, blue: 0.1, alpha: 1))
                ctx.fillEllipse(in: CGRect(x: target.x - 3, y: target.y - 3, width: 6, height: 6))
            }
            ctx.restoreGState()
        }

        guard let cg = ctx.makeImage() else {
            exit(4)
        }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            exit(5)
        }
        try? data.write(to: URL(fileURLWithPath: outPath))
        print("rendered \(outPath)  \(w)x\(h)")
    }
}
