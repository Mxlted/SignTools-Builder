import Foundation

struct Activity: Identifiable, Codable {
    var id = UUID()
    var date = Date()
    let message: String
    var detail: String?
    var log: String?
    enum Kind: String, Codable {
        case service, discovery, job, success, jobFailure, cancelled, failure

        var isJob: Bool {
            switch self {
            case .job, .success, .jobFailure, .cancelled: return true
            default: return false
            }
        }
    }
    let kind: Kind
}

/// Keeps recent activity between launches, next to the connection settings.
enum ActivityHistory {
    static let limit = 100
    private static let keptLogs = 10

    private static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SignTools Builder/activity.json")
    }

    static func load() -> [Activity] {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([Activity].self, from: $0) } ?? []
    }

    static func save(_ activity: [Activity]) {
        var logs = 0
        let entries = activity.filter { $0.kind != .job }.map { entry in
            var entry = entry
            if entry.log != nil {
                logs += 1
                if logs > keptLogs { entry.log = nil }
            }
            return entry
        }
        // History is a convenience. Signing continues if the disk is full.
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        guard let data = try? JSONEncoder().encode(entries), (try? data.write(to: file, options: .atomic)) != nil else { return }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
