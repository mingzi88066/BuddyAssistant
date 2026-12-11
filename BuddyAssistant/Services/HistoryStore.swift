import Foundation

/// 领取历史: JSON 文件持久化, 保留最近 500 条。
@MainActor
final class HistoryStore: ObservableObject {
    @Published private(set) var records: [ClaimRecord] = []

    private static let maxRecords = 500

    private static var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("claim-history.json")
    }

    func load() async {
        guard let data = try? Data(contentsOf: Self.fileURL),
              let stored = try? JSONDecoder().decode([ClaimRecord].self, from: data) else { return }
        records = stored
    }

    func add(_ record: ClaimRecord) {
        records.insert(record, at: 0)
        if records.count > Self.maxRecords {
            records.removeLast(records.count - Self.maxRecords)
        }
        save()
    }

    func records(for accountId: UUID) -> [ClaimRecord] {
        records.filter { $0.accountId == accountId }
    }

    func clear() {
        records = []
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(records) {
            try? data.write(to: Self.fileURL, options: .atomic)
        }
    }
}
