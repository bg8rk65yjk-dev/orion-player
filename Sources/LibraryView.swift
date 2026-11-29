import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        NavigationStack {
            Group {
                if library.entries.isEmpty {
                    EmptyStateView(
                        title: "媒体库是空的",
                        message: "在影片详情页点右上角书签，就能把它加入媒体库并记录观看进度。",
                        systemImage: "bookmark"
                    )
                } else {
                    List {
                        ForEach(library.entries) { entry in
                            NavigationLink(value: entry) {
                                HStack(spacing: 12) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(Color.white.opacity(0.08))
                                        if let url = entry.posterURL {
                                            AsyncImage(url: url) { image in
                                                image.resizable().scaledToFill()
                                            } placeholder: {
                                                ProgressView().tint(.white.opacity(0.4))
                                            }
                                        }
                                    }
                                    .frame(width: 54, height: 80)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(entry.name).font(.headline)
                                        Text(entry.resumeLabel)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        ProgressView(value: entry.progressFraction)
                                            .tint(.orange)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                        }
                        .onDelete { indexSet in
                            for index in indexSet {
                                library.remove(library.entries[index])
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .background(Color.black)
            .navigationTitle("媒体库")
            .navigationDestination(for: LibraryEntry.self) { entry in
                DetailView(meta: entry.asMetaItem)
            }
        }
    }
}

extension LibraryEntry {
    var asMetaItem: MetaItem {
        MetaItem(
            id: id,
            type: type,
            name: name,
            poster: poster,
            background: nil,
            logo: nil,
            description: nil,
            releaseInfo: nil,
            imdbRating: nil,
            runtime: nil,
            genres: nil,
            videos: nil
        )
    }
}
