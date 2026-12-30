// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
// Gets the text out of documents. Everything happens on this Mac, also reading pictures and scans.
import AppKit
import PDFKit
import UniformTypeIdentifiers
import Vision

enum DocumentError: LocalizedError {
    case unreadable(String), empty(String), kind(String), tooBig(String)
    var errorDescription: String? {
        switch self {
        case .unreadable(let n): "\"\(n)\" cannot be opened. Is the file protected or damaged?"
        case .empty(let n): "No text was found in \"\(n)\"."
        case .kind(let n): "\"\(n)\" is not a kind of file that \(Product.name) can read. PDF, Word, text and images do work."
        case .tooBig(let n): "\"\(n)\" is too large. It can be at most 100 MB."
        }
    }
}

enum Documents {
    static let kinds: [UTType] = [.pdf, .plainText, .text, .rtf, .html, .image, .sourceCode, .json, .commaSeparatedText, .xml]
        + ["org.openxmlformats.wordprocessingml.document", "com.microsoft.word.doc", "org.oasis-open.opendocument.text", "net.daringfireball.markdown"].compactMap { UTType($0) }

    static func read(_ u: URL, room: Int) async throws -> Attachment {
        try await Task.detached(priority: .userInitiated) { try extract(u, room: room) }.value
    }
    static func extract(_ u: URL, room: Int) throws -> Attachment {
        let name = u.lastPathComponent, info = try? u.resourceValues(forKeys: [.contentTypeKey, .fileSizeKey, .isRegularFileKey])
        guard info?.isRegularFile == true else { throw DocumentError.kind(name) }
        guard (info?.fileSize ?? 0) <= 100_000_000 else { throw DocumentError.tooBig(name) }
        let type = info?.contentType ?? .data, most = room * 3       // bytes that fit, see Limits.tokens
        var text = "", seen = false, more = false
        if type.conforms(to: .pdf) {
            guard let d = PDFDocument(url: u), !d.isLocked else { throw DocumentError.unreadable(name) }
            for i in 0..<d.pageCount where !more { autoreleasepool {      // without the pool every page's picture stays in memory until the end
                guard let p = d.page(at: i), text.utf8.count <= most else { return }
                var s = (p.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if s.count < 12, let img = picture(p) { let r = (try? recognise(img)) ?? ""; if r.count > s.count { s = r; seen = true } }
                if !s.isEmpty { text += (text.isEmpty ? "" : "\n\n") + s }
                if text.utf8.count > most { more = i + 1 < d.pageCount }
            } }
        } else if type.conforms(to: .image) {
            guard let src = CGImageSourceCreateWithURL(u as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { throw DocumentError.unreadable(name) }
            text = try recognise(img); seen = true
        } else if ["docx", "doc", "rtf", "odt", "html", "htm"].contains(u.pathExtension.lowercased()) {
            let kind: NSAttributedString.DocumentType = ["docx": .officeOpenXML, "doc": .docFormat, "rtf": .rtf, "odt": .openDocument][u.pathExtension.lowercased()] ?? .html
            if kind == .html { text = plain(html: try string(u, name)) }      // not through AppKit: that would fetch pictures from the internet
            else { guard let a = try? NSAttributedString(url: u, options: [.documentType: kind], documentAttributes: nil) else { throw DocumentError.unreadable(name) }; text = a.string }
        } else if type.conforms(to: .text) || type.conforms(to: .json) || type.conforms(to: .xml) || info?.contentType == nil || type.identifier.hasPrefix("dyn.") {
            text = try string(u, name)
        } else { throw DocumentError.kind(name) }
        text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw DocumentError.empty(name) }
        let (part, cut) = head(text, bytes: most)
        return Attachment(name: name, text: part, cut: cut || more, recognised: seen)
    }
    /// The first part of a text, cut between words.
    static func head(_ s: String, bytes: Int) -> (String, Bool) {
        guard s.utf8.count > bytes else { return (s, false) }
        var i = s.utf8.index(s.startIndex, offsetBy: max(0, bytes)); while i > s.startIndex, i.samePosition(in: s) == nil { i = s.utf8.index(before: i) }
        let p = s[..<i]; return (String(p.lastIndex(where: { $0.isWhitespace }).map { p[..<$0] } ?? p), true)
    }
    private static func string(_ u: URL, _ name: String) throws -> String {
        guard let d = try? Data(contentsOf: u) else { throw DocumentError.unreadable(name) }
        if d.starts(with: [0xFF, 0xFE]) || d.starts(with: [0xFE, 0xFF]) { if let s = String(data: d, encoding: .utf16) { return s } }
        if d.prefix(4000).contains(0) { throw DocumentError.kind(name) }          // a program or another binary file
        guard let s = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .windowsCP1252) else { throw DocumentError.unreadable(name) }
        return s
    }
    static func plain(html: String) -> String {
        var s = html
        for (a, b) in [("(?is)<(script|style|head)\\b.*?</\\1>", " "), ("(?s)<!--.*?-->", " "), ("(?i)<(br|/p|/div|/li|/h[1-6]|/tr)\\b[^>]*>", "\n"), ("(?s)<[^>]+>", " ")] { s = s.replacingOccurrences(of: a, with: b, options: .regularExpression) }
        for (a, b) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&euro;", "€"), ("&eacute;", "é"), ("&euml;", "ë"), ("&amp;", "&")] { s = s.replacingOccurrences(of: a, with: b) }
        return s.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression).replacingOccurrences(of: "\\s*\\n\\s*\\n\\s*", with: "\n\n", options: .regularExpression)
    }
    private static func picture(_ p: PDFPage) -> CGImage? {
        let b = p.bounds(for: .mediaBox); guard b.width > 0, b.height > 0 else { return nil }
        let k = min(3, 3000 / max(b.width, b.height))
        return p.thumbnail(of: NSSize(width: b.width * k, height: b.height * k), for: .mediaBox).cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
    private static func recognise(_ i: CGImage) throws -> String {
        let r = VNRecognizeTextRequest(); r.recognitionLevel = .accurate; r.usesLanguageCorrection = true; r.recognitionLanguages = ["nl-NL", "en-US", "fr-FR", "de-DE"]
        try VNImageRequestHandler(cgImage: i).perform([r])
        return (r.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}
