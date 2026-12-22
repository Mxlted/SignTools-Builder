import Darwin
import Foundation
import Security
import SystemConfiguration

struct BuilderError: LocalizedError {
    /// What the main button should offer instead of trying again.
    enum Recovery: Equatable { case editConnection, copyCommand(String) }

    let errorDescription: String?
    /// A shorter statement of the problem for the history.
    let note: String?
    let recovery: Recovery?
    init(_ message: String, note: String? = nil, recovery: Recovery? = nil) {
        errorDescription = message
        self.note = note
        self.recovery = recovery
    }
}

struct Connection: Codable, Equatable {
    var address: String
    var port: Int
    var key: String

    var isLocal: Bool { address.hasPrefix("127.") }
    var url: String { "http://\(address):\(port)" }

    var serviceConfiguration: String {
        """
        builder:
          selfhosted:
            enable: true
            url: '\(url)'
            key: '\(key.replacingOccurrences(of: "'", with: "''"))'
        """
    }

    private static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SignTools Builder/connection.json")
    }

    static func loadOrCreate() throws -> Self {
        do {
            let saved = try Data(contentsOf: file)
            let settings = try JSONDecoder().decode(Self.self, from: saved)
            try settings.validate()
            return settings
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            let settings = Self(address: lanAddress ?? "127.0.0.1", port: 8090, key: try generateKey())
            try settings.save()
            return settings
        }
    }

    static func generateKey() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw BuilderError("macOS could not generate an authentication key.")
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    func validate() throws {
        var ip = in_addr()
        guard inet_pton(AF_INET, address, &ip) == 1 else {
            throw BuilderError("Select an IPv4 address on this Mac.")
        }
        guard (1...65535).contains(port) else {
            throw BuilderError("Enter a port between 1 and 65535.")
        }
        guard key.utf8.count >= 8, key == key.trimmingCharacters(in: .whitespacesAndNewlines),
              key.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw BuilderError("Use at least 8 characters for the key and remove any surrounding spaces or line breaks.")
        }
    }

    func save() throws {
        try validate()
        try FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(),
                                               withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        // The app sets umask 077 before startup, including for atomic replacements.
        try JSONEncoder().encode(self).write(to: Self.file, options: .atomic)
    }

    /// A private IPv4 address on the primary network, if there is one.
    static var lanAddress: String? {
        guard let store = SCDynamicStoreCreate(nil, "SignTools Builder" as CFString, nil, nil),
              let ipv4 = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any],
              let primary = ipv4["PrimaryInterface"] as? String else { return nil }
        let primaryIndex = if_nametoindex(primary)
        return localInterfaces.first { interface in
            guard interface.index == primaryIndex, interface.broadcast else { return false }
            let octets = interface.address.split(separator: ".").compactMap { UInt8($0) }
            guard octets.count == 4 else { return false }
            return octets[0] == 10 || (octets[0] == 192 && octets[1] == 168)
                || (octets[0] == 172 && (16...31).contains(octets[1]))
        }?.address
    }

    struct LocalInterface {
        let address: String
        let index: UInt32
        let broadcast: Bool
    }

    static var localInterfaces: [LocalInterface] {
        var interfaces: [LocalInterface] = []
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let first else { return [] }
        defer { freeifaddrs(first) }
        for item in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = item.pointee
            guard entry.ifa_flags & UInt32(IFF_UP) != 0, let address = entry.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
                           nil, 0, NI_NUMERICHOST) == 0 {
                let index = if_nametoindex(entry.ifa_name)
                if index != 0 {
                    interfaces.append(LocalInterface(address: String(cString: host), index: index,
                                                     broadcast: entry.ifa_flags & UInt32(IFF_BROADCAST) != 0))
                }
            }
        }
        return interfaces
    }
}
