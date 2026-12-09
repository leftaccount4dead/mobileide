import SwiftUI

enum FileAction {
    case open
    case newFile
    case newFolder
    case rename
    case delete
}

struct FileTreeItem: Identifiable {
    let node: FileNode
    let depth: Int
    var id: String { node.path }
}

struct FileTreeView: View {
    @Environment(\.palette) private var palette
    let root: FileNode
    let activePath: String?
    @Binding var expanded: Set<String>
    @Binding var filter: String
    let onSelect: (FileNode) -> Void
    let onAction: (FileAction, FileNode) -> Void

    private var items: [FileTreeItem] {
        let trimmed = filter.trimmed.lowercased()
        if !trimmed.isEmpty {
            let matches = root.flattenAll().filter {
                !$0.isDirectory && ($0.path.lowercased().contains(trimmed) || $0.name.lowercased().contains(trimmed))
            }
            return matches.prefix(120).map { FileTreeItem(node: $0, depth: 0) }
        }
        return flatten(root, depth: 0)
    }

    private func flatten(_ node: FileNode, depth: Int) -> [FileTreeItem] {
        var result: [FileTreeItem] = []
        for child in node.children ?? [] {
            result.append(FileTreeItem(node: child, depth: depth))
            if child.isDirectory, expanded.contains(child.path) {
                result.append(contentsOf: flatten(child, depth: depth + 1))
            }
        }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textTertiary)
                TextField("Filter files", text: $filter)
                    .font(.system(size: 13))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .foregroundStyle(palette.textPrimary)
                if !filter.isEmpty {
                    Button {
                        filter = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(palette.textTertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(palette.surfaceAlt)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            DividerLine()

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(items) { item in
                        row(item)
                    }
                    if items.isEmpty {
                        Text(filter.isEmpty ? "Empty folder" : "No matches")
                            .font(.system(size: 12))
                            .foregroundStyle(palette.textTertiary)
                            .padding(.vertical, 16)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .background(palette.surface)
    }

    private func row(_ item: FileTreeItem) -> some View {
        let node = item.node
        let isActive = node.path == activePath
        return Button {
            if node.isDirectory {
                withAnimation(.easeOut(duration: 0.16)) {
                    if expanded.contains(node.path) {
                        expanded.remove(node.path)
                    } else {
                        expanded.insert(node.path)
                    }
                }
            } else {
                onSelect(node)
            }
        } label: {
            HStack(spacing: 6) {
                if node.isDirectory {
                    Image(systemName: expanded.contains(node.path) ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(palette.textTertiary)
                        .frame(width: 10)
                    Image(systemName: expanded.contains(node.path) ? "folder.fill" : "folder")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.warning.opacity(0.9))
                } else {
                    Color.clear.frame(width: 10)
                    Image(systemName: node.symbol)
                        .font(.system(size: 11))
                        .foregroundStyle(isActive ? palette.accent : palette.textTertiary)
                        .frame(width: 14)
                }
                Text(node.name)
                    .font(Typography.mono(12.5))
                    .foregroundStyle(isActive ? palette.accent : palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                if !node.isDirectory, isActive {
                    Circle().fill(palette.accent).frame(width: 4, height: 4)
                }
            }
            .padding(.leading, CGFloat(item.depth) * 13 + 10)
            .padding(.trailing, 10)
            .padding(.vertical, 7)
            .background(isActive ? palette.accentSoft : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if node.isDirectory {
                Button {
                    expanded.insert(node.path)
                    onAction(.newFile, node)
                } label: { Label("New file", systemImage: "doc.badge.plus") }
                Button {
                    expanded.insert(node.path)
                    onAction(.newFolder, node)
                } label: { Label("New folder", systemImage: "folder.badge.plus") }
            } else {
                Button {
                    onSelect(node)
                } label: { Label("Open", systemImage: "arrow.up.right.square") }
            }
            Button {
                onAction(.rename, node)
            } label: { Label("Rename", systemImage: "pencil") }
            Divider()
            Button(role: .destructive) {
                onAction(.delete, node)
            } label: { Label("Delete", systemImage: "trash") }
        }
    }
}

extension FileNode {
    func flattenAll() -> [FileNode] {
        var result: [FileNode] = [self]
        for child in children ?? [] {
            result.append(contentsOf: child.flattenAll())
        }
        return result
    }

    func findByPath(_ path: String) -> FileNode? {
        if self.path == path { return self }
        for child in children ?? [] {
            if let found = child.findByPath(path) { return found }
        }
        return nil
    }
}
