import Foundation

/// Poseidon: the thread a `system.notify` notification is about.
///
/// The Gateway plugin adds `sessionKey` to the command's params. The key travels in the
/// notification's own identifier, so a tap still finds it after the app restarted, and
/// upstream's params, senders and `userInfo` stay as they are. Both apps use this file.
public struct PoseidonThreadLink: Equatable, Sendable {
    private static let prefix = "poseidon-thread."
    private static let maximumKeyLength = 512

    public let sessionKey: String

    /// Only full keys (`agent:<agent>:<rest>`): they name one thread without asking the Gateway.
    public init?(sessionKey: String?) {
        guard let key = sessionKey?.trimmingCharacters(in: .whitespacesAndNewlines),
              key.count <= Self.maximumKeyLength,
              key.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) })
        else { return nil }
        let parts = key.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count >= 3, parts[0].lowercased() == "agent", !parts.contains(where: \.isEmpty)
        else { return nil }
        self.sessionKey = key
    }

    public init?(notificationIdentifier identifier: String) {
        guard identifier.hasPrefix(Self.prefix) else { return nil }
        let parts = identifier.dropFirst(Self.prefix.count).split(separator: ".", maxSplits: 1)
        guard parts.count == 2, let data = Data(base64Encoded: String(parts[1])) else { return nil }
        self.init(sessionKey: String(data: data, encoding: .utf8))
    }

    /// A new notification identifier for these `system.notify` params; a plain UUID when they name no thread.
    public static func notificationIdentifier(paramsJSON: String?) -> String {
        struct Params: Decodable { let sessionKey: String? }
        let id = UUID().uuidString
        guard let data = paramsJSON?.data(using: .utf8),
              let params = try? JSONDecoder().decode(Params.self, from: data),
              let link = Self(sessionKey: params.sessionKey)
        else { return id }
        return "\(Self.prefix)\(id).\(Data(link.sessionKey.utf8).base64EncodedString())"
    }
}
