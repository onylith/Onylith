// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
// Shows the answers: headings, lists, tables, quotes and code. Own small parser; bold, links and the like go through Apple's.
import AppKit
import SwiftUI

enum Block: Equatable {
    case heading(Int, String), text(String), code(String, String), quote(String), rule
    case item(depth: Int, mark: String, String)
    case table([[String]])

    static func parse(_ s: String) -> [Block] {
        var r: [Block] = [], para: [String] = []; let lines = s.components(separatedBy: "\n"); var i = 0
        func flush() { if !para.isEmpty { r.append(.text(para.joined(separator: "\n"))); para = [] } }
        while i < lines.count {
            let l = lines[i], t = l.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("```") || t.hasPrefix("~~~") {
                flush(); let mark = String(t.prefix { $0 == t.first }), lang = t.dropFirst(mark.count).trimmingCharacters(in: .whitespaces); var body: [String] = []; i += 1
                let indent = l.prefix { $0 == " " }.count
                while i < lines.count { let x = lines[i].trimmingCharacters(in: .whitespaces); if x.hasPrefix(mark), x.allSatisfy({ $0 == mark.first }) { break }; let lead = lines[i].prefix { $0 == " " }.count; body.append(String(lines[i].dropFirst(min(indent, lead)))); i += 1 }
                r.append(.code(lang, body.joined(separator: "\n"))); i += 1; continue
            }
            if t.isEmpty { flush(); i += 1; continue }
            let hashes = t.prefix { $0 == "#" }.count
            if (1...6).contains(hashes), t.dropFirst(hashes).first == " " { flush(); r.append(.heading(hashes, t.dropFirst(hashes).trimmingCharacters(in: CharacterSet(charactersIn: " #")))); i += 1; continue }
            if t.count >= 3, let c = t.first, "-*_".contains(c), t.allSatisfy({ $0 == c || $0 == " " }), t.filter({ $0 == c }).count >= 3 { flush(); r.append(.rule); i += 1; continue }
            if t.hasPrefix(">") {
                flush(); var q: [String] = []
                while i < lines.count { let x = lines[i].trimmingCharacters(in: .whitespaces); guard x.hasPrefix(">") else { break }; q.append(x.dropFirst().trimmingCharacters(in: .whitespaces)); i += 1 }
                r.append(.quote(q.joined(separator: "\n"))); continue
            }
            if t.contains("|"), i + 1 < lines.count, isRuler(lines[i + 1]) {
                flush(); var rows = [cells(t)]; i += 2
                while i < lines.count, lines[i].contains("|"), !lines[i].trimmingCharacters(in: .whitespaces).isEmpty { rows.append(cells(lines[i])); i += 1 }
                let n = rows[0].count; r.append(.table(rows.map { Array(($0 + Array(repeating: "", count: n)).prefix(n)) })); continue
            }
            if let (mark, rest) = bullet(t) {
                flush(); let lead = l.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
                r.append(.item(depth: min(4, lead / 2), mark: mark, rest)); i += 1
                // a following indented line belongs to the item
                while i < lines.count, case .item(let d, let m, let old)? = r.last { let x = lines[i], y = x.trimmingCharacters(in: .whitespaces); guard x.hasPrefix("  "), !y.isEmpty, bullet(y) == nil, !y.hasPrefix("```"), !y.contains("|") else { break }; r[r.count - 1] = .item(depth: d, mark: m, old + "\n" + y); i += 1 }
                continue
            }
            para.append(l); i += 1
        }
        flush(); return r
    }
    static func bullet(_ t: String) -> (String, String)? {
        if let f = t.first, "-*+•".contains(f), t.dropFirst().first == " " {
            let x = t.dropFirst(2); if x.hasPrefix("[ ] ") { return ("☐", String(x.dropFirst(4))) }; if x.lowercased().hasPrefix("[x] ") { return ("☑", String(x.dropFirst(4))) }
            return ("•", x.trimmingCharacters(in: .whitespaces))
        }
        let n = t.prefix { $0.isASCII && $0.isNumber }; guard (1...4).contains(n.count) else { return nil }
        let x = t.dropFirst(n.count); guard let c = x.first, c == "." || c == ")", x.dropFirst().first == " " else { return nil }
        return (n + String(c), x.dropFirst(2).trimmingCharacters(in: .whitespaces))
    }
    static func isRuler(_ l: String) -> Bool { let t = l.trimmingCharacters(in: .whitespaces); return t.contains("-") && t.contains("|") && t.allSatisfy { "|-: ".contains($0) } }
    static func cells(_ l: String) -> [String] {
        var t = l.trimmingCharacters(in: .whitespaces); if t.hasPrefix("|") { t.removeFirst() }; if t.hasSuffix("|") && !t.hasSuffix("\\|") { t.removeLast() }
        return t.replacingOccurrences(of: "\\|", with: "\u{1}").components(separatedBy: "|").map { $0.replacingOccurrences(of: "\u{1}", with: "|").trimmingCharacters(in: .whitespaces) }
    }
    /// Bold, italics, code and links inside a line. Pictures are never fetched; only web and mail links can be clicked.
    static func inline(_ s: String, size: CGFloat = 14) -> AttributedString {
        var o = AttributedString.MarkdownParsingOptions(); o.interpretedSyntax = .inlineOnlyPreservingWhitespace; o.failurePolicy = .returnPartiallyParsedIfPossible
        var a = (try? AttributedString(markdown: s.replacingOccurrences(of: "<br>", with: "\n"), options: o)) ?? AttributedString(s)
        for r in a.runs { if let u = r.link, !["https", "http", "mailto"].contains(u.scheme?.lowercased() ?? "") { a[r.range].link = nil }; if r.imageURL != nil { a[r.range].imageURL = nil }
            if r.inlinePresentationIntent?.contains(.code) == true { a[r.range].backgroundColor = Color.primary.opacity(0.07); a[r.range].font = .system(size: size - 1, design: .monospaced) } }
        return a
    }
}

struct MarkdownView: View, Equatable {
    let text: String; var size: CGFloat = 14
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(Block.parse(text).enumerated()), id: \.offset) { _, b in BlockView(block: b, size: size).equatable() }
        }.font(.system(size: size)).frame(maxWidth: .infinity, alignment: .leading).environment(\.openURL, OpenURLAction { Self.follow($0); return .handled })
    }
    /// A link is written by the model, perhaps on the instructions of a document: show where it really goes before anything leaves this Mac.
    static func follow(_ u: URL) {
        let a = NSAlert(); a.messageText = u.scheme == "mailto" ? "Open an email?" : "Open this link?"
        a.informativeText = "\(u.absoluteString.count > 400 ? u.absoluteString.prefix(400) + "…" : u.absoluteString)\n\nEverything in this address goes to \(u.host() ?? "your mail app"). Open it only if you trust it."
        a.addButton(withTitle: "Cancel"); a.addButton(withTitle: "Open"); if a.runModal() == .alertSecondButtonReturn { NSWorkspace.shared.open(u) }
    }
}

private struct BlockView: View, Equatable {
    let block: Block, size: CGFloat
    nonisolated static func == (a: BlockView, b: BlockView) -> Bool { a.block == b.block && a.size == b.size }
    var body: some View {
        switch block {
        case .heading(let n, let s): Text(Block.inline(s, size: size)).font(.system(size: size + (n == 1 ? 5 : n == 2 ? 3 : 1), weight: .semibold)).padding(.top, 4).accessibilityAddTraits(.isHeader).textSelection(.enabled)
        case .text(let s): Text(Block.inline(s, size: size)).lineSpacing(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        case .item(let d, let m, let s):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(m).foregroundStyle(Look.soft).monospacedDigit().frame(minWidth: 16, alignment: .trailing)
                Text(Block.inline(s, size: size)).lineSpacing(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }.padding(.leading, CGFloat(d) * 18).accessibilityElement(children: .combine)
        case .quote(let s): Text(Block.inline(s, size: size)).lineSpacing(4).textSelection(.enabled).padding(.leading, 12).overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 1.5).fill(Look.accent.opacity(0.6)).frame(width: 3) }
        case .rule: Divider()
        case .code(let lang, let s): CodeView(language: lang, code: s, size: size)
        case .table(let rows): TableView(rows: rows, size: size)
        }
    }
}

private struct WritingKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { var writing: Bool { get { self[WritingKey.self] } set { self[WritingKey.self] = newValue } } }      // is this answer still being written?

struct CodeView: View {
    let language: String, code: String, size: CGFloat
    @Environment(\.writing) var writing
    /// Pieces of 40 lines. While an answer is written only the last piece changes, so only that one is measured and drawn again; a long program in one text costs more with every word.
    static func pieces(_ code: String, lines: Int = 40) -> [String] {
        var r: [String] = [], from = code.startIndex, n = 0; for i in code.indices where code[i] == "\n" { n += 1; if n == lines { r.append(String(code[from..<i])); from = code.index(after: i); n = 0 } }
        r.append(String(code[from...])); return r
    }
    private func text(_ s: String) -> some View { Text(s).font(.system(size: size - 1.5, design: .monospaced)).lineSpacing(3).textSelection(.enabled) }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack { Text(language.isEmpty ? "code" : language).font(.callout).foregroundStyle(Look.soft); Spacer(); CopyButton(text: code, what: "code") }.padding(.horizontal, 12).padding(.vertical, 6)
            Divider()
            ScrollView(.horizontal) {
                if writing { VStack(alignment: .leading, spacing: 3) { ForEach(Array(Self.pieces(code).enumerated()), id: \.offset) { _, s in text(s) } }.padding(12) } else { text(code).padding(12) }      // finished: one text, so that all of it can be selected at once
            }
        }.background(Look.card, in: RoundedRectangle(cornerRadius: 10)).overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Look.line) }
    }
}

/// As wide as its text, but at most `most`; then as high as the text needs at that width. (A plain frame in a Grid that can scroll sideways counts the height of one line, so that rows ran into each other.)
private struct Capped: Layout {
    let most: CGFloat
    func width(_ s: Subviews) -> CGFloat { min(s[0].sizeThatFits(.unspecified).width, most) }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { let w = width(subviews); return CGSize(width: w, height: subviews[0].sizeThatFits(.init(width: w, height: nil)).height) }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) { subviews[0].place(at: b.origin, proposal: .init(width: width(subviews), height: nil)) }
}

private struct TableView: View {
    let rows: [[String]], size: CGFloat
    var body: some View {
        ScrollView(.horizontal) {
            Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                    GridRow { ForEach(Array(row.enumerated()), id: \.offset) { _, c in Capped(most: row.count < 3 ? 300 : 230) { Text(Block.inline(c, size: size)).fontWeight(i == 0 ? .semibold : .regular).textSelection(.enabled) }.padding(.horizontal, 12).padding(.vertical, 7).frame(maxWidth: .infinity, alignment: .leading) } }
                        .background(i == 0 ? Look.card : .clear)
                    if i < rows.count - 1 { Divider().gridCellUnsizedAxes(.horizontal) }
                }
            }.overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Look.line) }.clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }
}

struct CopyButton: View {
    let text: String, what: String; var rich = false
    @State private var done = false
    var body: some View {
        Button { if rich { Rich.copy(text) } else { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }; done = true; Task { try? await Task.sleep(nanoseconds: 1_500_000_000); done = false } }
            label: { Label(done ? "Copied" : "Copy", systemImage: done ? "checkmark" : "doc.on.doc").font(.callout) }
            .buttonStyle(QuietButton()).accessibilityLabel(done ? "Copied" : "Copy \(what)").help("Copy \(what)")
    }
}
