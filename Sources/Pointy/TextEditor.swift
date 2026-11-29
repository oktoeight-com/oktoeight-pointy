import AppKit

/// The text tool's editor: a borderless field at the click that takes typing without making Pointy the
/// active app. Return places the text, Esc throws it away, and a click elsewhere places it too.
final class TextEditor: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    /// The typed text and where it sat on screen, in AppKit screen coordinates. Empty when everything
    /// was deleted, so editing an existing text down to nothing removes it.
    var onCommit: ((NSAttributedString, CGRect) -> Void)?
    var onEnd: (() -> Void)?

    private var panel: Panel?
    private var field: NSTextField?
    private var attributes: [NSAttributedString.Key: Any] = [:]

    var isEditing: Bool { panel != nil }
    var frame: CGRect? { panel?.frame }

    /// Opens the field with its text vertically centred on `point`, in screen coordinates.
    func begin(at point: CGPoint, font: NSFont, color: NSColor, level: NSWindow.Level, text: String = "") {
        commit()
        attributes = [.font: font, .foregroundColor: color]
        let f = NSTextField(string: text)
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = font
        f.textColor = color
        f.cell?.wraps = false
        f.cell?.isScrollable = true
        f.delegate = self
        f.placeholderAttributedString = NSAttributedString(string: "Type", attributes: [
            .font: font, .foregroundColor: color.withAlphaComponent(0.4),
        ])

        let height = ceil(font.ascender - font.descender + font.leading) + 4
        let p = Panel(contentRect: CGRect(x: point.x - 2, y: point.y - height / 2, width: 60, height: height),
                      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = NSWindow.Level(rawValue: level.rawValue + 1)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isFloatingPanel = true
        p.hidesOnDeactivate = false
        p.contentView = f
        p.delegate = self
        panel = p
        field = f
        fit()
        p.makeKeyAndOrderFront(nil)
        p.makeFirstResponder(f)
    }

    /// Places the text, if any, and closes the field.
    func commit() {
        guard let p = panel, let f = field else {
            return
        }
        let text = f.stringValue.trimmingCharacters(in: .whitespaces)
        let rect = p.frame
        let done = onCommit
        close()
        done?(NSAttributedString(string: text, attributes: attributes), rect)
    }

    func cancel() {
        onCancel?()
        close()
    }

    var onCancel: (() -> Void)?

    private func close() {
        panel?.delegate = nil
        panel?.orderOut(nil)
        panel = nil
        field = nil
        onEnd?()
    }

    /// Grows the field with its text, keeping the left edge where it was clicked.
    private func fit() {
        guard let p = panel, let f = field else {
            return
        }
        let text = f.stringValue.isEmpty ? "Type" : f.stringValue
        let width = ceil(NSAttributedString(string: text, attributes: attributes).size().width) + 16
        p.setContentSize(CGSize(width: max(40, width), height: p.frame.height))
    }

    /// Clicking into another app places the text.
    func windowDidResignKey(_ notification: Notification) {
        commit()
    }

    func controlTextDidChange(_ obj: Notification) {
        fit()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            commit()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            cancel()
            return true
        default:
            return false
        }
    }
}
