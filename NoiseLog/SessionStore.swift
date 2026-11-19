import Foundation

/// Sessions as JSON files in the app's Documents/Sessions folder (backed up with the phone).
final class SessionStore: ObservableObject {
    @Published private(set) var sessions: [NoiseSession] = []
    let directory: URL

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        directory = docs.appendingPathComponent("Sessions", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        load()
    }

    func load() {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        sessions = files.filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(NoiseSession.self, from: Data(contentsOf: $0)) }
            .filter { $0.seconds > 0 }
            .sorted { $0.start > $1.start }
    }

    func save(_ s: NoiseSession) {
        Self.write(s, in: directory)
        if let i = sessions.firstIndex(where: { $0.id == s.id }) {
            sessions[i] = s
        } else {
            sessions.insert(s, at: 0)
            sessions.sort { $0.start > $1.start }
        }
    }

    func delete(_ s: NoiseSession) {
        try? FileManager.default.removeItem(at: Self.file(s.id, in: directory))
        sessions.removeAll { $0.id == s.id }
    }

    static func file(_ id: UUID, in dir: URL) -> URL { dir.appendingPathComponent(id.uuidString + ".json") }

    static func write(_ s: NoiseSession, in dir: URL) {
        guard let data = try? JSONEncoder().encode(s) else { return }
        try? data.write(to: file(s.id, in: dir), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
