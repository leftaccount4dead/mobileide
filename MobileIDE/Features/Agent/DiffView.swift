import SwiftUI

struct DiffView: View {
    @Environment(\.palette) private var palette
    let old: String
    let new: String
    var collapsedContext: Int = 3

    private var result: LineDiffResult {
        LineDiff.compute(old: old, new: new)
    }

    var body: some View {
        let diff = result
        VStack(alignment: .leading, spacing: 0) {
            if diff.isIdentical {
                Text("No changes")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textTertiary)
                    .padding(12)
            } else {
                ForEach(diff.hunks) { hunk in
                    HStack(spacing: 6) {
                        Text("@@ -\(hunk.oldStart) +\(hunk.newStart) @@")
                            .font(Typography.mono(9.5))
                            .foregroundStyle(palette.textTertiary)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(palette.surfaceAlt)

                    ForEach(hunk.lines) { line in
                        diffLine(line)
                    }
                }
            }
        }
        .background(palette.codeBackground)
    }

    private func diffLine(_ line: DiffLine) -> some View {
        let background: Color = {
            switch line.kind {
            case .insertion: return palette.insertion
            case .removal: return palette.removal
            case .context: return .clear
            }
        }()
        let marker: String = {
            switch line.kind {
            case .insertion: return "+"
            case .removal: return "−"
            case .context: return " "
            }
        }()
        let markerColor: Color = {
            switch line.kind {
            case .insertion: return palette.mint
            case .removal: return palette.danger
            case .context: return palette.textTertiary
            }
        }()
        return HStack(alignment: .top, spacing: 0) {
            Text(line.oldNumber.map(String.init) ?? "")
                .font(Typography.mono(9))
                .foregroundStyle(palette.textTertiary)
                .frame(width: 26, alignment: .trailing)
            Text(line.newNumber.map(String.init) ?? "")
                .font(Typography.mono(9))
                .foregroundStyle(palette.textTertiary)
                .frame(width: 26, alignment: .trailing)
            Text(marker)
                .font(Typography.mono(10, .semibold))
                .foregroundStyle(markerColor)
                .frame(width: 14)
            Text(line.text.isEmpty ? " " : line.text)
                .font(Typography.mono(10.5))
                .foregroundStyle(palette.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(.vertical, 1)
        .padding(.trailing, 6)
        .background(background)
    }
}

/// Lightweight Markdown renderer for assistant messages: fenced code blocks,
/// inline code, headings and bullet lists. Not a full Markdown engine.
struct AssistantMarkdown: View {
    @Environment(\.palette) private var palette
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .code(let language, let code):
                    VStack(alignment: .leading, spacing: 0) {
                        if !language.isEmpty {
                            Text(language.uppercased())
                                .font(.system(size: 8.5, weight: .bold, design: .rounded))
                                .tracking(0.8)
                                .foregroundStyle(palette.textTertiary)
                                .padding(.horizontal, 9)
                                .padding(.top, 7)
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            Text(code)
                                .font(Typography.mono(11))
                                .foregroundStyle(palette.textPrimary)
                                .textSelection(.enabled)
                                .padding(9)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.codeBackground)
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(palette.border))
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                case .text(let string):
                    Text(inlineAttributed(string))
                        .font(.system(size: 13.5))
                        .foregroundStyle(palette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
        }
    }

    private enum Block {
        case text(String)
        case code(String, String)
    }

    private var blocks: [Block] {
        var output: [Block] = []
        var inCode = false
        var language = ""
        var buffer: [String] = []

        func flushText() {
            let string = buffer.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !string.isEmpty { output.append(.text(string)) }
            buffer = []
        }

        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("```") {
                if inCode {
                    output.append(.code(language, buffer.joined(separator: "\n")))
                    buffer = []
                    language = ""
                    inCode = false
                } else {
                    flushText()
                    language = String(line.dropFirst(3)).trimmed
                    inCode = true
                }
                continue
            }
            buffer.append(line)
        }
        if inCode {
            output.append(.code(language, buffer.joined(separator: "\n")))
        } else {
            flushText()
        }
        return output
    }

    private func inlineAttributed(_ string: String) -> AttributedString {
        if let attributed = try? AttributedString(markdown: string, options: AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )) {
            return attributed
        }
        return AttributedString(string)
    }
}
