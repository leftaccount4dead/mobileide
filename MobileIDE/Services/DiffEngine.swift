import Foundation

/// A single line in a unified diff.
struct DiffLine: Identifiable, Equatable {
    enum Kind {
        case context
        case insertion
        case removal
    }

    let id = UUID()
    var kind: Kind
    var text: String
    var oldNumber: Int?
    var newNumber: Int?
}

struct DiffHunk: Identifiable, Equatable {
    let id = UUID()
    var oldStart: Int
    var newStart: Int
    var lines: [DiffLine]
}

struct LineDiffResult: Equatable {
    var lines: [DiffLine]
    var hunks: [DiffHunk]
    var addedCount: Int
    var removedCount: Int
    var isIdentical: Bool { addedCount == 0 && removedCount == 0 }
}

/// Line diff built on the standard library's Myers implementation
/// (`CollectionDifference`). Produces unified-diff hunks for the UI.
enum LineDiff {
    static func compute(old: String, new: String) -> LineDiffResult {
        let oldLines = split(old)
        let newLines = split(new)
        return compute(oldLines: oldLines, newLines: newLines)
    }

    static func compute(oldLines: [String], newLines: [String]) -> LineDiffResult {
        if oldLines == newLines {
            let lines = oldLines.enumerated().map { index, text in
                DiffLine(kind: .context, text: text, oldNumber: index + 1, newNumber: index + 1)
            }
            return LineDiffResult(lines: lines, hunks: [], addedCount: 0, removedCount: 0)
        }

        // Guard against pathological inputs: fall back to a coarse replace when
        // the files are enormous, so the UI never blocks.
        let total = oldLines.count + newLines.count
        if total > 20_000 {
            return coarseDiff(oldLines: oldLines, newLines: newLines)
        }

        let difference = newLines.difference(from: oldLines)
        var removed = Set<Int>()
        var inserted = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let offset, _, _):
                removed.insert(offset)
            case .insert(let offset, _, _):
                inserted.insert(offset)
            }
        }

        var lines: [DiffLine] = []
        lines.reserveCapacity(max(oldLines.count, newLines.count))
        var added = 0
        var removedCount = 0
        var oldIndex = 0
        var newIndex = 0

        while oldIndex < oldLines.count || newIndex < newLines.count {
            if oldIndex < oldLines.count, removed.contains(oldIndex) {
                lines.append(DiffLine(kind: .removal, text: oldLines[oldIndex], oldNumber: oldIndex + 1, newNumber: nil))
                removedCount += 1
                oldIndex += 1
                continue
            }
            if newIndex < newLines.count, inserted.contains(newIndex) {
                lines.append(DiffLine(kind: .insertion, text: newLines[newIndex], oldNumber: nil, newNumber: newIndex + 1))
                added += 1
                newIndex += 1
                continue
            }
            if oldIndex < oldLines.count, newIndex < newLines.count {
                lines.append(DiffLine(kind: .context, text: oldLines[oldIndex], oldNumber: oldIndex + 1, newNumber: newIndex + 1))
                oldIndex += 1
                newIndex += 1
            } else if oldIndex < oldLines.count {
                lines.append(DiffLine(kind: .removal, text: oldLines[oldIndex], oldNumber: oldIndex + 1, newNumber: nil))
                removedCount += 1
                oldIndex += 1
            } else if newIndex < newLines.count {
                lines.append(DiffLine(kind: .insertion, text: newLines[newIndex], oldNumber: nil, newNumber: newIndex + 1))
                added += 1
                newIndex += 1
            }
        }

        return LineDiffResult(
            lines: lines,
            hunks: makeHunks(lines: lines),
            addedCount: added,
            removedCount: removedCount
        )
    }

    static func split(_ text: String) -> [String] {
        if text.isEmpty { return [] }
        var lines = text.components(separatedBy: "\n")
        if text.hasSuffix("\n") { lines.removeLast() }
        return lines
    }

    static func unifiedText(old: String, new: String, path: String) -> String {
        let result = compute(old: old, new: new)
        guard !result.isIdentical else { return "" }
        var output = "--- a/\(path)\n+++ b/\(path)\n"
        for hunk in result.hunks {
            let oldCount = hunk.lines.filter { $0.kind != .insertion }.count
            let newCount = hunk.lines.filter { $0.kind != .removal }.count
            output += "@@ -\(hunk.oldStart),\(oldCount) +\(hunk.newStart),\(newCount) @@\n"
            for line in hunk.lines {
                switch line.kind {
                case .context: output += " \(line.text)\n"
                case .insertion: output += "+\(line.text)\n"
                case .removal: output += "-\(line.text)\n"
                }
            }
        }
        return output
    }

    // MARK: - Hunks

    private static func makeHunks(lines: [DiffLine], context: Int = 3) -> [DiffHunk] {
        let changedIndices = lines.indices.filter { lines[$0].kind != .context }
        guard let first = changedIndices.first, let last = changedIndices.last else { return [] }

        // Group nearby changes: a gap larger than two context windows starts a
        // new hunk so the preview stays readable.
        var clusters: [(Int, Int)] = []
        var clusterStart = first
        var clusterEnd = first
        for index in changedIndices.dropFirst() {
            if index - clusterEnd > context * 2 + 1 {
                clusters.append((clusterStart, clusterEnd))
                clusterStart = index
            }
            clusterEnd = index
        }
        clusters.append((clusterStart, clusterEnd))
        _ = last

        return clusters.map { start, end in
            let lower = max(0, start - context)
            let upper = min(lines.count - 1, end + context)
            let slice = Array(lines[lower...upper])
            return DiffHunk(
                oldStart: slice.compactMap(\.oldNumber).first ?? 0,
                newStart: slice.compactMap(\.newNumber).first ?? 0,
                lines: slice
            )
        }
    }

    private static func coarseDiff(oldLines: [String], newLines: [String]) -> LineDiffResult {
        var lines: [DiffLine] = []
        let count = max(oldLines.count, newLines.count)
        var added = 0
        var removed = 0
        for index in 0..<count {
            if index < oldLines.count, index < newLines.count, oldLines[index] == newLines[index] {
                lines.append(DiffLine(kind: .context, text: oldLines[index], oldNumber: index + 1, newNumber: index + 1))
            } else {
                if index < oldLines.count {
                    lines.append(DiffLine(kind: .removal, text: oldLines[index], oldNumber: index + 1, newNumber: nil))
                    removed += 1
                }
                if index < newLines.count {
                    lines.append(DiffLine(kind: .insertion, text: newLines[index], oldNumber: nil, newNumber: index + 1))
                    added += 1
                }
            }
        }
        return LineDiffResult(lines: lines, hunks: makeHunks(lines: lines), addedCount: added, removedCount: removed)
    }
}
