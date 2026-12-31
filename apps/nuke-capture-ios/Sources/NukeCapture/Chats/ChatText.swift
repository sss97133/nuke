// ChatText.swift: an agent's words as they were written. Agents write Markdown; SwiftUI draws bold, code and links inside a line by itself, and this
// file adds the forms that take a line of their own: headings, lists, code, tables, quotes.

import SwiftUI

enum ChatBlock: Equatable {
    case heading(String)
    case paragraph(String)
    case item(marker: String, depth: Int, text: String)
    case code(String)
    /// The first row is the head.
    case table([[String]])
    case quote(String)
    case rule

    static func parse(_ source: String) -> [ChatBlock] {
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var out: [ChatBlock] = []; var paragraph: [String] = []; var i = 0
        func flush() { if !paragraph.isEmpty { out.append(.paragraph(paragraph.joined(separator: "\n"))); paragraph = [] } }
        while i < lines.count {
            let line = lines[i].trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                flush(); i += 1; var code: [String] = []
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") { code.append(lines[i]); i += 1 }
                i += 1; out.append(.code(code.joined(separator: "\n"))); continue
            }
            if line.isEmpty { flush(); i += 1; continue }
            if line.hasPrefix("|"), i + 1 < lines.count, isDivider(lines[i + 1]) {
                flush(); var rows = [cells(line)]; i += 2
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") { rows.append(cells(lines[i])); i += 1 }
                let wide = rows.map(\.count).max() ?? 0
                out.append(.table(rows.map { $0 + Array(repeating: "", count: wide - $0.count) })); continue
            }
            if let m = line.wholeMatch(of: /#{1,6}\s+(.+?)\s*#*/) { flush(); out.append(.heading(String(m.1))); i += 1; continue }
            if line.wholeMatch(of: /(-\s*){3,}|(\*\s*){3,}|(_\s*){3,}/) != nil { flush(); out.append(.rule); i += 1; continue }
            if let m = lines[i].wholeMatch(of: /(\s*)([-*+•]|\d{1,3}[.)])\s+(.+)/) {
                flush()
                let marker = String(m.2); let depth = min(m.1.replacing("\t", with: "    ").count / 2, 3)
                var text = String(m.3).trimmingCharacters(in: .whitespaces); i += 1
                // a line that starts nothing of its own belongs to the item above it
                while i < lines.count, continues(lines[i]) { text += "\n" + lines[i].trimmingCharacters(in: .whitespaces); i += 1 }
                out.append(.item(marker: marker.first?.isNumber == true ? marker : "•", depth: depth, text: text)); continue
            }
            if line.hasPrefix(">") {
                flush(); var quote: [String] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    quote.append(lines[i].trimmingCharacters(in: .whitespaces).dropFirst().trimmingCharacters(in: .whitespaces)); i += 1
                }
                out.append(.quote(quote.joined(separator: "\n"))); continue
            }
            paragraph.append(line); i += 1
        }
        flush()
        return out
    }

    private static func isDivider(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        return t.hasPrefix("|") && t.contains("-") && t.allSatisfy { "|-: ".contains($0) }
    }

    private static func continues(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        return !t.isEmpty && !t.hasPrefix("```") && !t.hasPrefix("|") && !t.hasPrefix("#") && !t.hasPrefix(">")
            && t.prefixMatch(of: /([-*+•]|\d{1,3}[.)])\s/) == nil
    }

    /// The cells of a table's row. A bar inside code or after a backslash belongs to the text.
    private static func cells(_ line: String) -> [String] {
        var row: [String] = []; var cell = ""; var code = false; var escaped = false
        for c in line.trimmingCharacters(in: .whitespaces) {
            if escaped { cell += c == "|" ? "|" : "\\" + String(c); escaped = false; continue }
            switch c {
            case "\\": escaped = true
            case "`": code.toggle(); cell.append(c)
            case "|" where !code: row.append(cell.trimmingCharacters(in: .whitespaces)); cell = ""
            default: cell.append(c)
            }
        }
        row.append(cell.trimmingCharacters(in: .whitespaces))
        if row.first == "" { row.removeFirst() }
        if row.last == "" { row.removeLast() }
        return row
    }

    /// Bold, code and links inside a line. A link that is not a web page (a file on the computer) stays as its words.
    static func inline(_ text: String) -> AttributedString {
        guard var out = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else { return AttributedString(text) }
        for run in out.runs { if let link = run.link, link.scheme != "https", link.scheme != "http" { out[run.range].link = nil } }
        return out
    }
}

struct ChatText: View, Equatable {
    let source: String

    var body: some View {
        VStack(alignment: .leading, spacing: NukeSpace.sm) {
            ForEach(Array(ChatBlock.parse(source).enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let t): Text(ChatBlock.inline(t)).font(.headline).padding(.top, NukeSpace.xs).accessibilityAddTraits(.isHeader)
                case .paragraph(let t): Text(ChatBlock.inline(t))
                case .item(let marker, let depth, let t):
                    HStack(alignment: .firstTextBaseline, spacing: NukeSpace.sm) {
                        Text(marker).foregroundStyle(.secondary).monospacedDigit()
                        Text(ChatBlock.inline(t))
                    }
                    .padding(.leading, CGFloat(depth) * NukeSpace.lg)
                case .code(let t):
                    ScrollView(.horizontal) { Text(t).font(.caption.monospaced()).padding(NukeSpace.md) }
                        .scrollIndicators(.hidden)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: NukeRadius.small, style: .continuous))
                case .table(let rows): table(rows)
                case .quote(let t):
                    Text(ChatBlock.inline(t)).foregroundStyle(.secondary).padding(.leading, NukeSpace.md)
                        .overlay(alignment: .leading) { Capsule().fill(Color(.separator)).frame(width: 3) }
                case .rule: Divider()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    private func table(_ rows: [[String]]) -> some View {
        ScrollView(.horizontal) {
            Grid(alignment: .topLeading, horizontalSpacing: NukeSpace.lg, verticalSpacing: NukeSpace.sm) {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            Text(ChatBlock.inline(cell)).fontWeight(i == 0 ? .semibold : .regular).frame(maxWidth: 220, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if i == 0 { Divider().gridCellUnsizedAxes(.horizontal) }
                }
            }
            .font(.footnote)
            .padding(.vertical, NukeSpace.xs)
        }
        .scrollIndicators(.hidden)
    }
}
