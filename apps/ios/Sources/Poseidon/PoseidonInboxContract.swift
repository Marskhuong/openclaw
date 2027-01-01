import Foundation
import OpenClawKit
import OpenClawProtocol

struct InboxItem: Decodable, Identifiable, Sendable {
    struct Pending: Decodable {
        let state, text: String
    }

    struct Attachment: Decodable {
        let idx, bytes: Int
        let name, mime: String
    }

    let id, kind, title, summary, source: String
    let createdAt: Int
    let reviewDue: Bool
    let pending: Pending?
    let url: String?
    let attachments: [Attachment]
    let actions: [String]

    var symbol: String {
        switch self.kind {
        case "link": "link"
        case "photo": "photo"
        case "audio": "waveform"
        case "note": "note.text"
        default: "doc"
        }
    }
}

struct InboxHistoryRow: Decodable, Identifiable, Sendable {
    let id, kind, title, outcome, outcomeText: String
    let at: Int
}

struct InboxPage<Row: Decodable & Sendable>: Decodable, Sendable {
    struct Counts: Decodable {
        let work, history: Int
    }

    let now: Int
    let counts: Counts
    let items: [Row]
}

enum InboxKind: String, CaseIterable {
    case all, link, photo, audio, note

    var title: String {
        switch self {
        case .all: "Tất cả"
        case .link: "Link"
        case .photo: "Ảnh"
        case .audio: "Ghi âm"
        case .note: "Ghi chú"
        }
    }

    func matches(_ item: InboxItem) -> Bool {
        self == .all || self.rawValue == item.kind
    }
}

enum InboxOutcome: String, CaseIterable {
    case all, ticktick, karakeep, done, removed

    var title: String {
        switch self {
        case .all: "Tất cả"
        case .ticktick: "TickTick"
        case .karakeep: "Karakeep"
        case .done: "Tự làm xong"
        case .removed: "Đã bỏ"
        }
    }

    func matches(_ row: InboxHistoryRow) -> Bool {
        self == .all || self.rawValue == row.outcome
    }
}

enum InboxReminder: String, CaseIterable {
    case tonight = "Tối nay 20:00"
    case tomorrow = "Sáng mai 9:00"
    case monday = "Thứ Hai tới 9:00"

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Ho_Chi_Minh") ?? TimeZone(secondsFromGMT: 7 * 3600) ?? .gmt
        return calendar
    }

    func date(from now: Date) -> Date? {
        let calendar = Self.calendar
        let days = switch self {
        case .tonight: 0
        case .tomorrow: 1
        case .monday: (8 - calendar.component(.weekday, from: now)) % 7 + 1
        }
        guard let day = calendar.date(byAdding: .day, value: days, to: now),
              let date = calendar.date(bySettingHour: self == .tonight ? 20 : 9, minute: 0, second: 0, of: day),
              date > now else { return nil }
        return date
    }
}

enum InboxCategory: String, CaseIterable {
    case references = "References"
    case knowledge = "Knowledge"
    case ideas = "Ideas"

    var message: String {
        "Lưu mục Inbox này vào Karakeep, danh mục \(self.rawValue)."
    }
}

enum InboxDeadline: String, CaseIterable {
    case today = "Hôm nay"
    case tomorrow = "Ngày mai"
    case none = "Không đặt ngày"
}

struct InboxTaskDraft {
    var title: String
    var deadline = InboxDeadline.none
    var custom = ""

    var when: String {
        let typed = self.custom.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty { return "hạn \(typed)" }
        return switch self.deadline {
        case .today: "hạn hôm nay"
        case .tomorrow: "hạn ngày mai"
        case .none: "không đặt ngày"
        }
    }

    var name: String {
        self.title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var message: String {
        "Tạo task TickTick cho mục Inbox này: “\(self.name)”, \(self.when)."
    }
}

struct InboxError: LocalizedError {
    let message: String
    var errorDescription: String? {
        self.message
    }
}

struct InboxAPI {
    typealias Params = [String: OpenClawProtocol.AnyCodable]
    let request: @MainActor (String, Params) async throws -> Data

    struct Envelope<Value: Decodable & Sendable>: Decodable, Sendable {
        let ok: Bool
        let result: Value?
        let error: String?
    }

    struct Mutation: Decodable {
        let id: String
        let status: String?
        let reviewAfter: Int?
    }

    struct Attachment: Decodable {
        let tooLarge: Bool?
        let bytes: Int
        let offset, next: Int?
        let base64, name, mime: String?

        func data() throws -> Data {
            if self.tooLarge == true || self
                .bytes > 8 * 1024 * 1024 { throw InboxError(message: "Tệp quá lớn để mở trên iPhone.") }
            guard let base64, let data = Data(base64Encoded: base64) else {
                throw InboxError(message: "Không đọc được tệp.")
            }
            return data
        }
    }

    struct Session: Decodable {
        let sessionKey, label: String
    }

    @MainActor
    func sessionAction<Value: Decodable & Sendable>(_ action: String, _ payload: Params) async throws -> Value {
        try await self.pluginAction("lana-inbox", "screen.\(action)", payload)
    }

    @MainActor
    func pluginAction<Value: Decodable & Sendable>(
        _ plugin: String,
        _ action: String,
        _ payload: Params) async throws -> Value
    {
        let data = try await self.request("plugins.sessionAction", [
            "pluginId": .init(plugin), "actionId": .init(action), "payload": .init(payload),
        ])
        let response = try await GatewayPayloadDecoding.decode(Envelope<Value>.self, from: data)
        guard response.ok, let result = response.result else {
            throw InboxError(message: response.error ?? "Không đọc được kết quả từ Gateway.")
        }
        return result
    }

    @MainActor
    func session(for id: String) async throws -> String {
        let session: Session = try await self.sessionAction("session", ["id": .init(id)])
        guard session.sessionKey == "agent:main:inbox-\(id)" else {
            throw InboxError(message: "Cuộc thảo luận không khớp với mục Inbox.")
        }
        _ = try await self.request("sessions.create", [
            "key": .init(session.sessionKey), "agentId": .init("main"),
            "surface": .init("plugin-dock"), "displayName": .init(session.label),
        ])
        return session.sessionKey
    }
}
