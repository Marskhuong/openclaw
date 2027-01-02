import Foundation
import OpenClawChatUI
import OpenClawKit
import OpenClawProtocol

enum InboxAction: String, Identifiable {
    case link = "open_link"
    case photo = "view_photo"
    case audio = "play_audio"
    case now = "do_now"
    case task, save, discuss, discard
    case later = "defer"

    var id: String {
        self.rawValue
    }

    var presentation: (label: String, symbol: String) {
        switch self {
        case .link: ("Mở link", "arrow.up.right")
        case .photo: ("Xem ảnh", "photo")
        case .audio: ("Nghe ghi âm", "play.fill")
        case .now: ("Làm ngay", "checkmark.circle")
        case .task: ("Tạo task", "plus.circle")
        case .save: ("Lưu Karakeep", "bookmark")
        case .later: ("Hẹn xem lại", "clock")
        case .discuss: ("Thảo luận", "bubble.left")
        case .discard: ("Bỏ khỏi Inbox", "xmark")
        }
    }
}

struct InboxLine: Equatable {
    enum Part: Equatable {
        case text(String)
        case image(id: String, alt: String, size: CGSize)
    }

    let user: Bool
    /// Words and pictures in the order Lana wrote them, so a frame of a video stays next to its explanation.
    let parts: [Part]

    var text: String {
        self.parts.compactMap {
            if case let .text(text) = $0 {
                text
            } else { nil }
        }.joined(separator: "\n")
    }

    init?(_ payload: OpenClawProtocol.AnyCodable) {
        guard let row = try? GatewayPayloadDecoding.decode(payload, as: OpenClawChatMessage.self),
              ["assistant", "user"].contains(row.role) else { return nil }
        self.parts = row.content.compactMap { content in
            switch content.type {
            case "text":
                let text = content.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return text.isEmpty ? nil : .text(text)
            case "image":
                guard let id = content.artifactId, OpenClawChatMediaKind.image.acceptsManagedArtifactID(id)
                else { return nil }
                return .image(id: id, alt: content.alt ?? "", size: CGSize(
                    width: max(1, content.width ?? 16), height: max(1, content.height ?? 9)))
            default: return nil
            }
        }
        guard !self.parts.isEmpty else { return nil }
        self.user = row.role == "user"
    }
}

@MainActor
@Observable
final class InboxEntry: Identifiable {
    let id: String
    private(set) var api: InboxAPI
    private(set) var item: InboxItem
    var panel: InboxAction?
    var task: InboxTaskDraft
    var draft = ""
    var error: String?
    var busy = false
    private(set) var messages: [InboxLine] = []
    private(set) var questions: [OpenClawQuestionCardModel] = []
    private(set) var running = false
    private(set) var revision = 0
    private(set) var key: String?
    private var awaitingRun = false

    init(item: InboxItem, api: InboxAPI) {
        self.id = item.id
        self.item = item
        self.task = InboxTaskDraft(title: item.title)
        self.api = api
    }

    var actions: [InboxAction] {
        self.item.actions.compactMap(InboxAction.init(rawValue:))
    }

    func update(_ item: InboxItem) {
        self.item = item
        if let panel, !self.actions.contains(panel) { self.panel = nil }
    }

    /// A new connection to the same Gateway: an open discussion reads on from there.
    func reconnect(_ api: InboxAPI) {
        self.api = api
        self.error = nil
        self.revision += 1
    }

    func toggle(_ action: InboxAction) {
        self.panel = self.panel == action ? nil : action
    }

    func perform(in inbox: PoseidonInbox, _ operation: @MainActor () async throws -> Void) async {
        guard !self.busy else { return }
        self.busy = true
        self.error = nil
        do {
            try await operation()
        } catch {
            self.error = error.localizedDescription
        }
        await inbox.refresh()
        self.busy = false
    }

    func confirm(_ panel: InboxAction, in inbox: PoseidonInbox, until: Date? = nil) async {
        guard panel == self.panel, self.actions.contains(panel) else { return }
        let action: String
        var params: InboxAPI.Params = ["id": .init(self.id)]
        switch panel {
        case .now: action = "complete"
        case .discard: action = "discard"
        case .later:
            guard let until, until > Date.now else {
                self.error = "Giờ hẹn phải ở tương lai."
                return
            }
            action = "defer"
            params["until"] = .init(Int(until.timeIntervalSince1970 * 1000))
        default: return
        }
        await self.perform(in: inbox) {
            let result: InboxAPI.Mutation = try await self.api.sessionAction(action, params)
            guard result.id == self.id else { throw InboxError(message: "Không kiểm được kết quả.") }
            self.panel = nil
        }
    }

    func media(_ action: InboxAction) async throws -> Data {
        let prefix = action == .photo ? "image/" : "audio/"
        let files = self.item.attachments
        guard let file = files.first(where: { $0.mime.hasPrefix(prefix) }) ?? files.first else {
            throw InboxError(message: "Không tìm thấy tệp.")
        }
        var data = Data()
        var total: Int?
        while true {
            try Task.checkCancellation()
            let part: InboxAPI.Attachment = try await self.api.sessionAction("attachment", [
                "id": .init(self.id), "idx": .init(file.idx), "offset": .init(data.count),
            ])
            let chunk = try part.data()
            let end = data.count + chunk.count
            guard part.offset == data.count, total == nil || part.bytes == total,
                  !chunk.isEmpty, chunk.count <= 45000, end <= part.bytes,
                  part.next == (end == part.bytes ? nil : end)
            else {
                throw InboxError(message: "Tệp tải về không đầy đủ.")
            }
            data.append(chunk)
            total = part.bytes
            if part.next == nil { return data }
        }
    }

    private func session() async throws -> String {
        if let key { return key }
        let key = try await self.api.session(for: self.id)
        self.key = key
        return key
    }

    func send(_ text: String, in inbox: PoseidonInbox, fromComposer: Bool = false) async {
        guard !self.busy, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        self.panel = .discuss
        await self.perform(in: inbox) {
            let key = try await self.session()
            _ = try await self.api.request("chat.send", [
                "sessionKey": .init(key), "message": .init(text), "idempotencyKey": .init(UUID().uuidString),
            ])
            self.awaitingRun = true
            if fromComposer, self.draft == text { self.draft = "" }
        }
        self.revision += 1
    }

    func choose(_ value: String, for card: OpenClawQuestionCardModel, in inbox: PoseidonInbox) async {
        guard !self.busy, let question = card.record.questions.first, card.record.questions.count == 1,
              question.multiselect != true, question.options.contains(where: { ($0.value ?? $0.label) == value })
        else { return }
        if card.selectedOptions[question.questionid] != [value] {
            card.toggleOption(questionID: question.questionid, value: value)
        }
        await self.answer(card, in: inbox)
    }

    func answer(_ card: OpenClawQuestionCardModel, in inbox: PoseidonInbox) async {
        guard !self.busy, self.questions.contains(where: { $0 === card }),
              let answers = card.beginSubmission() else { return }
        await self.perform(in: inbox) {
            let request = OpenClawChatGatewayRequests.resolveQuestion(id: card.id, answers: answers)
            do {
                let data = try await self.api.request(request.method, request.params)
                try card.markAnsweredLocally(answers: OpenClawChatGatewayPayloadCodec.decodeQuestionAnswer(data))
                self.awaitingRun = true
            } catch {
                card.failSubmission(error.localizedDescription)
                throw error
            }
        }
        self.revision += 1
    }

    func observe(in inbox: PoseidonInbox) async {
        guard !self.busy else { return }
        do {
            let key = try await self.session()
            while !Task.isCancelled {
                let wasActive = self.running || self.awaitingRun || !self.questions.isEmpty
                try await self.read(key)
                self.awaitingRun = false
                let active = self.running || !self.questions.isEmpty
                if wasActive, !active { await inbox.refresh() }
                guard active || wasActive else { return }
                try await Task.sleep(for: .seconds(2))
            }
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    private func read(_ key: String) async throws {
        let data = try await self.api.request("chat.history", ["sessionKey": .init(key), "limit": .init(100)])
        let history = try await GatewayPayloadDecoding.decode(OpenClawChatHistoryPayload.self, from: data)
        guard history.sessionKey == key else { throw InboxError(message: "Sai cuộc thảo luận.") }
        self.messages = (history.messages ?? []).compactMap(InboxLine.init)
        self.running = history.sessionInfo?.hasActiveRun == true || history.inFlightRun != nil
        let list = try await self.api.request("question.list", [:])
        let records = try await GatewayPayloadDecoding.decode(QuestionListResult.self, from: list)
        self.questions = records.questions.compactMap { record in
            guard record.sessionkey == key, record.status == .pending,
                  record.expiresatms > Int(Date.now.timeIntervalSince1970 * 1000) else { return nil }
            if let card = self.questions.first(where: { $0.id == record.id }) {
                card.apply(record: record)
                return card
            }
            return OpenClawQuestionCardModel(record: record)
        }
    }
}
