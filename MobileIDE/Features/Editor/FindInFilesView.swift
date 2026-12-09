import SwiftUI

struct FindInFilesView: View {
    @ObservedObject var workspace: WorkspaceModel
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    var onOpen: (String, Int) -> Void

    @State private var query = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(palette.textTertiary)
                    TextField("Search project files", text: $query)
                        .font(Typography.mono(13))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .foregroundStyle(palette.textPrimary)
                        .onSubmit { runSearch() }
                    if workspace.isSearching {
                        ProgressView().controlSize(.mini)
                    }
                }
                .padding(10)
                .background(palette.surfaceAlt)
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(palette.border))
                .clipShape(RoundedRectangle(cornerRadius: 11))
                .padding(Space.md)

                if workspace.searchResults.isEmpty {
                    Spacer()
                    EmptyState(
                        symbol: "doc.text.magnifyingglass",
                        title: workspace.isSearching ? "Searching…" : "Find in files",
                        message: "Search across every text file in the project. Results show the file, line and matching text."
                    )
                    Spacer()
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(workspace.searchResults) { match in
                                Button {
                                    onOpen(match.path, match.line)
                                } label: {
                                    HStack(alignment: .top, spacing: 9) {
                                        Text("\(match.line)")
                                            .font(Typography.mono(10))
                                            .foregroundStyle(palette.textTertiary)
                                            .frame(width: 34, alignment: .trailing)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(match.path)
                                                .font(Typography.mono(10.5))
                                                .foregroundStyle(palette.accent)
                                                .lineLimit(1)
                                            Text(match.preview)
                                                .font(Typography.mono(11.5))
                                                .foregroundStyle(palette.textSecondary)
                                                .lineLimit(2)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 9)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                DividerLine()
                            }
                        }
                    }
                }
            }
            .background(palette.background.ignoresSafeArea())
            .navigationTitle("Find in files")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Search") { runSearch() }
                        .fontWeight(.semibold)
                        .disabled(query.trimmed.count < 2)
                }
            }
        }
    }

    private func runSearch() {
        let text = query
        Task { await workspace.findInFiles(text) }
    }
}
