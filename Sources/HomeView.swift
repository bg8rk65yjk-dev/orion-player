import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var store: AddonStore
    @EnvironmentObject private var library: LibraryStore
    @StateObject private var model = HomeViewModel()

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    if !library.continueWatching.isEmpty {
                        continueRow
                    }

                    if model.isLoading && model.rows.isEmpty {
                        loadingRows
                    }

                    if let error = model.errorMessage {
                        ErrorBanner(text: error)
                            .padding(.horizontal, 16)
                    }

                    ForEach(model.rows) { row in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(row.title)
                                    .font(.headline)
                                Text(row.addonName)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }
                            .padding(.horizontal, 16)

                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: 12) {
                                    ForEach(row.metas) { meta in
                                        NavigationLink(value: meta) {
                                            PosterCard(meta: meta)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 16)
                            }
                        }
                    }
                }
                .padding(.vertical, 16)
            }
            .background(Color.black)
            .navigationTitle("Orion")
            .navigationDestination(for: MetaItem.self) { meta in
                DetailView(meta: meta)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await model.reload() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .task {
                await store.seedDefaultsIfNeeded()
                await model.loadIfNeeded()
            }
        }
    }

    private var continueRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("继续观看")
                .font(.headline)
                .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(library.continueWatching) { entry in
                        VStack(alignment: .leading, spacing: 6) {
                            ZStack(alignment: .bottom) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(Color.white.opacity(0.08))
                                    if let url = entry.posterURL {
                                        AsyncImage(url: url) { image in
                                            image.resizable().scaledToFill()
                                        } placeholder: {
                                            ProgressView().tint(.white.opacity(0.4))
                                        }
                                    }
                                }
                                .frame(width: 120, height: 180)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                                GeometryReader { geo in
                                    Rectangle()
                                        .fill(Color.orange)
                                        .frame(width: geo.size.width * entry.progressFraction, height: 3)
                                }
                                .frame(width: 120, height: 3)
                            }
                            Text(entry.name)
                                .font(.footnote)
                                .foregroundStyle(.white)
                                .lineLimit(2)
                                .frame(width: 120, alignment: .leading)
                            Text(entry.resumeLabel)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .frame(width: 120, alignment: .leading)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private var loadingRows: some View {
        VStack(spacing: 20) {
            ForEach(0..<3, id: \.self) { _ in
                HStack(spacing: 12) {
                    ForEach(0..<4, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.white.opacity(0.06))
                            .frame(width: 120, height: 180)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
    }
}
