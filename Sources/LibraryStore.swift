import Foundation

struct LibraryEntry: Codable, Identifiable, Hashable {
    var id: String
    var type: String
    var name: String
    var poster: String?
    var progressSeconds: Double
    var durationSeconds: Double
    var updatedAt: Date

    var posterURL: URL? { poster.flatMap { URL(string: $0) } }

    var progressFraction: Double {
        guard durationSeconds > 0 else { return 0 }
        return min(1, max(0, progressSeconds / durationSeconds))
    }

    var resumeLabel: String {
        guard progressSeconds > 0 else { return "未观看" }
        let minutes = Int(progressSeconds) / 60
        return "已看到 \(minutes) 分钟"
    }
}

@MainActor
final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()

    @Published private(set) var entries: [LibraryEntry] = []

    private let storageKey = "orion.library.entries"

    private init() { load() }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([LibraryEntry].self, from: data) else { return }
        entries = decoded.sorted { $0.updatedAt > $1.updatedAt }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }

    func toggleSaved(_ meta: MetaItem) {
        if isSaved(meta.id) {
            entries.removeAll { $0.id == meta.id }
        } else {
            entries.insert(
                LibraryEntry(
                    id: meta.id,
                    type: meta.type,
                    name: meta.name,
                    poster: meta.poster,
                    progressSeconds: 0,
                    durationSeconds: 0,
                    updatedAt: Date()
                ),
                at: 0
            )
        }
        persist()
    }

    func isSaved(_ id: String) -> Bool {
        entries.contains { $0.id == id }
    }

    func ensureEntry(for meta: MetaItem) -> LibraryEntry {
        if let existing = entries.first(where: { $0.id == meta.id }) { return existing }
        let entry = LibraryEntry(
            id: meta.id,
            type: meta.type,
            name: meta.name,
            poster: meta.poster,
            progressSeconds: 0,
            durationSeconds: 0,
            updatedAt: Date()
        )
        entries.insert(entry, at: 0)
        persist()
        return entry
    }

    func progress(for id: String) -> Double {
        entries.first(where: { $0.id == id })?.progressSeconds ?? 0
    }

    func updateRemoteProgress(id: String, name: String, seconds: Double, duration: Double) {
        if let index = entries.firstIndex(where: { $0.id == id }) {
            entries[index].progressSeconds = seconds
            entries[index].durationSeconds = duration
            entries[index].updatedAt = Date()
            let updated = entries.remove(at: index)
            entries.insert(updated, at: 0)
        } else {
            entries.insert(
                LibraryEntry(id: id, type: "remote", name: name, poster: nil, progressSeconds: seconds, durationSeconds: duration, updatedAt: Date()),
                at: 0
            )
        }
        persist()
    }

    func updateProgress(id: String, seconds: Double, duration: Double) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].progressSeconds = seconds
        entries[index].durationSeconds = duration
        entries[index].updatedAt = Date()
        let updated = entries.remove(at: index)
        entries.insert(updated, at: 0)
        persist()
    }

    func remove(_ entry: LibraryEntry) {
        entries.removeAll { $0.id == entry.id }
        persist()
    }

    var continueWatching: [LibraryEntry] {
        entries.filter { $0.progressSeconds > 30 && $0.progressFraction < 0.95 }
    }
}
