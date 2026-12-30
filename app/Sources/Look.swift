// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
// Colours, buttons and the text field. Everything else is standard macOS.
import AppKit
import SwiftUI

enum Look {
    private static func pair(_ light: NSColor, _ dark: NSColor) -> Color { Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }) }
    private static func rgb(_ h: Int, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a) }
    static let accent = pair(rgb(0x0F766E), rgb(0x5EC9BD))      // text and symbols
    static let fill = pair(rgb(0x0F766E), rgb(0x0F766E))        // behind white text
    static let mine = pair(rgb(0xE3F1EF), rgb(0x1D3B38))        // the user's own words
    static let card = pair(rgb(0x000000, 0.035), rgb(0xFFFFFF, 0.06))
    static let line = pair(rgb(0x000000, 0.14), rgb(0xFFFFFF, 0.18))
    static let soft = pair(rgb(0x5A5F66), rgb(0xAEB3BA))        // less important text; at least 4.5 : 1 on every background here
    static let warn = pair(rgb(0x9A3412), rgb(0xFDBA74))
    static let column: CGFloat = 740
}

struct QuietButton: ButtonStyle {
    var on = false
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.foregroundStyle(on ? AnyShapeStyle(Look.accent) : over ? AnyShapeStyle(.primary) : AnyShapeStyle(Look.soft)).padding(.horizontal, 8).padding(.vertical, 5).background(on ? Look.accent.opacity(c.isPressed ? 0.3 : over ? 0.22 : 0.16) : Color.primary.opacity(c.isPressed ? 0.14 : over ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle()).onHover { over = $0 }
    }
}
struct CardButton: ButtonStyle {
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.frame(maxWidth: .infinity, alignment: .leading).padding(14).background(Color.primary.opacity(c.isPressed ? 0.12 : over ? 0.07 : 0.035), in: RoundedRectangle(cornerRadius: 12)).overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Look.line) }.contentShape(Rectangle()).onHover { over = $0 }
    }
}

/// A text field that grows. Return sends, Shift-Return starts a new line, files can be pasted.
struct InputField: NSViewRepresentable {
    @Binding var text: String; @Binding var height: CGFloat
    let hint: String; var size: CGFloat = 14
    let send: () -> Void, files: ([URL]) -> Void

    final class Field: NSTextView {
        var hint = "", pasteFiles: (([URL]) -> Void)?
        override func paste(_ s: Any?) {
            if let u = NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !u.isEmpty { pasteFiles?(u) } else { pasteAsPlainText(s) }
        }
        override func draw(_ r: NSRect) {
            super.draw(r)
            if string.isEmpty { (hint as NSString).draw(at: NSPoint(x: textContainerInset.width + 5, y: textContainerInset.height), withAttributes: [.font: font!, .foregroundColor: NSColor(Look.soft)]) }
        }
        override func didChangeText() { super.didChangeText(); needsDisplay = true }
        override func registerForDraggedTypes(_ t: [NSPasteboard.PasteboardType]) { super.registerForDraggedTypes([.string]) }       // files dropped here go to the window
    }
    @MainActor final class Boss: NSObject, NSTextViewDelegate {
        var p: InputField; var fresh = true; let steps = UndoManager(); init(_ p: InputField) { self.p = p }
        func textDidChange(_ n: Notification) { guard let v = n.object as? Field else { return }; p.text = v.string; fit(v) }
        func textView(_ v: NSTextView, doCommandBy s: Selector) -> Bool {
            if s == #selector(NSResponder.insertTab(_:)) { v.window?.selectNextKeyView(v); return true }; if s == #selector(NSResponder.insertBacktab(_:)) { v.window?.selectPreviousKeyView(v); return true }
            guard s == #selector(NSResponder.insertNewline(_:)) else { return false }
            if NSEvent.modifierFlags.contains(.shift) { v.insertNewlineIgnoringFieldEditor(nil); return true }
            p.send(); return true
        }
        func undoManager(for view: NSTextView) -> UndoManager? { steps }
        func fit(_ v: NSTextView) {
            guard let l = v.layoutManager, let c = v.textContainer else { return }; l.ensureLayout(for: c)
            let h = min(200, max(20, ceil(l.usedRect(for: c).height)) + v.textContainerInset.height * 2); if abs(h - p.height) > 0.5 { DispatchQueue.main.async { self.p.height = h } }
        }
    }
    func makeCoordinator() -> Boss { Boss(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let s = NSScrollView(), storage = NSTextStorage(), layout = NSLayoutManager(), box = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(layout); layout.addTextContainer(box); box.widthTracksTextView = true
        let v = Field(frame: .zero, textContainer: box)
        v.delegate = context.coordinator; v.font = .systemFont(ofSize: 14); v.textContainerInset = NSSize(width: 4, height: 8); v.isRichText = false; v.allowsUndo = true; v.drawsBackground = false; v.isVerticallyResizable = true; v.autoresizingMask = [.width]
        v.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude); v.isAutomaticQuoteSubstitutionEnabled = false; v.isAutomaticDashSubstitutionEnabled = false; v.isContinuousSpellCheckingEnabled = true
        v.setAccessibilityLabel("Your question"); s.documentView = v; s.drawsBackground = false; s.hasVerticalScroller = true; s.autohidesScrollers = true; s.scrollerStyle = .overlay
        return s
    }
    func updateNSView(_ s: NSScrollView, context: Context) {
        guard let v = s.documentView as? Field else { return }; let b = context.coordinator; b.p = self
        v.hint = hint; v.pasteFiles = files
        if v.string != text, !v.hasMarkedText() { v.string = text; b.steps.removeAllActions(); v.needsDisplay = true; v.setSelectedRange(NSRange(location: (text as NSString).length, length: 0)) }
        if v.font?.pointSize != size { v.font = .systemFont(ofSize: size) }
        b.fit(v)
        if b.fresh { b.fresh = false; let walking = NSApp.currentEvent?.type == .keyDown; DispatchQueue.main.async { if !(walking && v.window?.firstResponder is NSTableView) { v.window?.makeFirstResponder(v) } } }      // someone walking through the list with the arrow keys stays there
    }
}
