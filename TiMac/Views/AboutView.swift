//
//  AboutView.swift
//  TiMac
//
//  The About window: version, license, a link to the source, and the bundled
//  acknowledgements (README.md) and license texts.
//

import SwiftUI

struct AboutView: View {
    static let sourceURL = URL(string: "https://github.com/webdeck/TiMac")!

    private enum Document: String, CaseIterable, Identifiable {
        case acknowledgements = "Acknowledgements"
        case gpl = "GPL-3.0"
        case lgpl = "LGPL-2.1"
        case apache = "Apache-2.0"
        var id: Self { self }

        /// Bundled files shown for this tab, in order
        var files: [String] {
            switch self {
            case .acknowledgements: return ["README.md"]
            case .gpl: return ["LICENSE.md"]
            case .lgpl: return ["LGPL-2.1.txt"]
            case .apache: return ["Apache-2.0.txt", "swift-log-NOTICE.txt"]
            }
        }
    }

    @State private var document = Document.acknowledgements

    private var info: [String: Any] { Bundle.main.infoDictionary ?? [:] }

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 16) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 96, height: 96)
                VStack(alignment: .leading, spacing: 6) {
                    Text(info["CFBundleDisplayName"] as? String ?? "TiMac")
                        .font(.title.bold())
                    Text("Version \(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))")
                        .foregroundStyle(.secondary)
                    Text(info["NSHumanReadableCopyright"] as? String ?? "")
                    Text("TiMac is free software, distributed WITHOUT ANY WARRANTY, under the GNU General Public License version 3 or later. Files ported from MAME keep their LGPL-2.1+ or BSD-3-Clause terms. The complete source code, including those files, is available at:")
                        .fixedSize(horizontal: false, vertical: true)
                    Link(Self.sourceURL.absoluteString, destination: Self.sourceURL)
                }
                Spacer(minLength: 0)
            }
            Picker("", selection: $document) {
                ForEach(Document.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(Self.render(document.files).enumerated()), id: \.offset) { _, block in
                        switch block {
                        case .text(let text):
                            Text(text)
                        case .table(let rows):
                            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                                    GridRow {
                                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                            Text(cell).fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                    if (index == 0) { Divider() }
                                }
                            }
                            .padding(.leading, 12)
                        }
                    }
                }
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
            }
            .id(document)   // back to the top when the tab changes
            .background(Color(nsColor: .textBackgroundColor))
            .border(Color(nsColor: .separatorColor))
        }
        .padding()
        .frame(width: 720, height: 640)
    }

    private enum Block {
        case text(AttributedString)
        case table([[AttributedString]])   // first row is the header
    }

    /// Simple line-based Markdown: headings, bullets, quotes and tables,
    /// with inline links, bold and code. Plain-text files pass through as they are.
    private static func render(_ files: [String]) -> [Block] {
        var blocks: [Block] = []
        var text = AttributedString()
        var rows: [[AttributedString]] = []
        func flushText() {
            while (text.characters.last == "\n") { text.characters.removeLast() }
            if (!text.characters.isEmpty) { blocks.append(.text(text)) }
            text = AttributedString()
        }
        for name in files {
            guard let url = Bundle.main.url(forResource: name, withExtension: nil),
                  let contents = try? String(contentsOf: url, encoding: .utf8) else {
                text += AttributedString("\(name) is missing from the app bundle.\n")
                continue
            }
            if (!name.hasSuffix(".md")) {
                text += AttributedString(contents + "\n\n")
                continue
            }
            for line in contents.components(separatedBy: "\n") {
                if (line.hasPrefix("|")) {
                    let cells = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                    if (cells.allSatisfy { $0.allSatisfy { "-: ".contains($0) } }) { continue }   // separator row
                    if (rows.isEmpty) { flushText() }
                    rows.append(cells.map { cell in
                        var rendered = renderLine(cell)
                        if (rows.isEmpty) { rendered.font = .body.bold() }
                        return rendered
                    })
                    continue
                }
                if (!rows.isEmpty) {
                    blocks.append(.table(rows))
                    rows = []
                    if (line.isEmpty) { continue }   // the block spacing stands in for the blank line
                }
                text += renderLine(line) + AttributedString("\n")
            }
            if (!rows.isEmpty) { blocks.append(.table(rows)); rows = [] }
        }
        flushText()
        return blocks
    }

    private static func renderLine(_ rawLine: String) -> AttributedString {
        var line = rawLine
        var font: Font?
        if let hashes = line.firstIndex(where: { $0 != "#" }), (hashes > line.startIndex), (line[hashes] == " ") {
            let level = line.distance(from: line.startIndex, to: hashes)
            font = (level == 1) ? .title2.bold() : (level == 2) ? .title3.bold() : .headline
            line = String(line[line.index(after: hashes)...])
        } else if (line.hasPrefix(">")) {
            line = "    " + line.dropFirst().trimmingCharacters(in: .whitespaces)
        } else if (line.hasPrefix("- ")) {
            line = "• " + line.dropFirst(2)
        }
        // Relative links point into the repository
        line = line.replacingOccurrences(of: #"\]\((?!https?:)"#, with: "](\(sourceURL.absoluteString)/blob/main/",
                                         options: .regularExpression)
        var rendered = (try? AttributedString(markdown: line, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(line)
        if let font { rendered.font = font }
        return rendered
    }
}
