// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
// Answers for other programs: a letter pasted in Mail or Word must look like the letter on the screen, without stars and hashes.
import AppKit

enum Rich {
    static func escape(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;") }
    private static func line(_ s: String) -> String {
        let a = Block.inline(s); var r = ""
        for x in a.runs {
            var t = escape(String(a[x.range].characters)).replacingOccurrences(of: "\n", with: "<br>"); let i = x.inlinePresentationIntent ?? []
            if i.contains(.code) { t = "<code>\(t)</code>" }; if i.contains(.stronglyEmphasized) { t = "<b>\(t)</b>" }; if i.contains(.emphasized) { t = "<i>\(t)</i>" }; if i.contains(.strikethrough) { t = "<s>\(t)</s>" }
            if let u = x.link { t = "<a href=\"\(escape(u.absoluteString))\">\(t)</a>" }; r += t
        }
        return r
    }
    static func html(_ markdown: String) -> String {
        var r = "<html><head><meta charset=\"utf-8\"></head><body style=\"font-family: Helvetica, Arial, sans-serif; font-size: 12pt\">", stack: [(depth: Int, tag: String)] = []
        func close(to d: Int) { while let l = stack.last, l.depth > d { r += "</li></\(l.tag)>"; stack.removeLast() } }
        for b in Block.parse(markdown) {
            if case .item(let d, let m, let s) = b {
                close(to: d); let tag = m.first?.isNumber == true ? "ol" : "ul", start = Int(m.prefix { $0.isNumber }) ?? 1
                if let l = stack.last, l.depth == d, l.tag == tag { r += "</li>" } else { if let l = stack.last, l.depth == d { r += "</li></\(l.tag)>"; stack.removeLast() }; r += tag == "ol" && start != 1 ? "<ol start=\"\(start)\">" : "<\(tag)>"; stack.append((d, tag)) }
                r += "<li>" + ("☐☑".contains(m) ? m + " " : "") + line(s); continue
            }
            close(to: -1)
            switch b {
            case .heading(let n, let s): r += "<h\(min(n, 4))>\(line(s))</h\(min(n, 4))>"
            case .text(let s): r += "<p>\(line(s))</p>"
            case .quote(let s): r += "<blockquote>\(line(s))</blockquote>"
            case .rule: r += "<hr>"
            case .code(_, let s): r += "<pre>\(escape(s))</pre>"
            case .table(let rows): r += "<table border=\"1\" cellspacing=\"0\" cellpadding=\"4\">" + rows.enumerated().map { i, x in "<tr>" + x.map { i == 0 ? "<th>\(line($0))</th>" : "<td>\(line($0))</td>" }.joined() + "</tr>" }.joined() + "</table>"
            case .item: break
            }
        }
        close(to: -1); return r + "</body></html>"
    }
    static func plain(_ markdown: String) -> String {
        func t(_ s: String) -> String { String(Block.inline(s).characters) }
        var r = "", list = false
        for b in Block.parse(markdown) {
            var s = "", item = false
            switch b {
            case .heading(_, let x), .text(let x), .quote(let x): s = t(x)
            case .item(let d, let m, let x): s = String(repeating: "  ", count: d) + m + " " + t(x); item = true
            case .rule: s = "—"
            case .code(_, let x): s = x
            case .table(let rows): s = rows.map { $0.map(t).joined(separator: "\t") }.joined(separator: "\n")
            }
            r += (r.isEmpty ? "" : item && list ? "\n" : "\n\n") + s; list = item
        }
        return r
    }
    /// The html is our own and points to nothing outside, so reading it fetches nothing.
    @MainActor static func text(html: String) -> NSAttributedString? { try? NSAttributedString(data: Data(html.utf8), options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil) }
    @MainActor static func copy(_ markdown: String) {
        let p = NSPasteboard.general, h = html(markdown); p.clearContents(); let i = NSPasteboardItem(); i.setString(plain(markdown), forType: .string); i.setString(h, forType: .html)
        if let a = text(html: h), let d = try? a.data(from: NSRange(location: 0, length: a.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) { i.setData(d, forType: .rtf) }
        p.writeObjects([i])
    }
}
