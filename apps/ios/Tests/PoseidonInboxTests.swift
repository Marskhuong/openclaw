import Foundation
import OpenClawChatUI
import OpenClawProtocol
import Testing
@testable import OpenClaw

@MainActor
final class InboxFixture {
    static let work = #"""
    {"ok":true,"result":{"now":123,"counts":{"work":5,"history":4},"items":[
      {"id":"abc123def0","kind":"link","title":"Lịch triển lãm tháng Giêng","summary":"Xem giờ mở cửa và các buổi hướng dẫn vào cuối tuần.","source":"Chia sẻ","createdAt":100,"reviewDue":true,"pending":null,"url":"https://example.org","attachments":[],"actions":["open_link","save","task","defer","discuss","discard"]},
      {"id":"2","kind":"note","title":"Chuẩn bị danh sách câu hỏi","summary":"","source":"Ghi chú nhanh","createdAt":99,"reviewDue":false,"pending":{"state":"proposed","text":"Chờ xác nhận"},"url":null,"attachments":[],"actions":["discuss"]},
      {"id":"3","kind":"audio","title":"Ý tưởng cho buổi đọc sách","summary":"","source":"Ghi âm","createdAt":98,"reviewDue":false,"pending":null,"url":null,"attachments":[{"idx":3,"name":"a.wav","mime":"audio/wav","bytes":9}],"actions":["play_audio","task","defer","discuss","discard"]},
      {"id":"4","kind":"photo","title":"Bản phác thảo góc làm việc","summary":"","source":"Chia sẻ","createdAt":97,"reviewDue":false,"pending":null,"url":null,"attachments":[{"idx":1,"name":"a.png","mime":"image/png","bytes":1}],"actions":["view_photo","discuss","discard"]},
      {"id":"5","kind":"file","title":"Tài liệu lớp nhiếp ảnh","summary":"","source":"Chat với Lana","createdAt":96,"reviewDue":false,"pending":null,"url":null,"attachments":[],"actions":["save","discuss"]}
    ]}}
    """#
    static let history = #"""
    {"ok":true,"result":{"now":124,"counts":{"work":5,"history":4},"items":[
      {"id":"a","kind":"note","title":"Đặt lịch với nhóm thiết kế","outcome":"ticktick","outcomeText":"Đã tạo task TickTick","at":100},
      {"id":"b","kind":"link","title":"Thư viện ảnh tư liệu","outcome":"karakeep","outcomeText":"Đã lưu vào Karakeep","at":99},
      {"id":"c","kind":"audio","title":"Gọi cho nhà in","outcome":"done","outcomeText":"Đã tự làm xong","at":98},
      {"id":"d","kind":"note","title":"Thông tin cũ","outcome":"removed","outcomeText":"Đã bỏ khỏi Inbox","at":97}
    ]}}
    """#
    static let chat = #"""
    {"sessionKey":"agent:main:inbox-abc123def0","messages":[
      {"role":"system","content":"ignore"},
      {"role":"user","content":"Cuối tuần có buổi nào phù hợp không?"},
      {"role":"toolResult","content":"ignore"},
      {"role":"assistant","content":[{"type":"thinking","text":"ignore"},{"type":"text","text":"Có buổi hướng dẫn sáng thứ Bảy. Anh muốn em nhắc trước một ngày không?"}]},
      {"role":"assistant","content":"  "}
    ]}
    """#
    static let picture = "artifact_managed_image_0b54a1de-6f0e-4c39-9d0c-1d7c5f1f2a11"
    static let pictures = #"""
    {"sessionKey":"agent:main:inbox-abc123def0","messages":[
      {"role":"user","content":"Tóm tắt video"},
      {"role":"assistant","content":[{"type":"text","text":"**0:07** mở đầu"},
        {"type":"image","artifactId":"\#(picture)","alt":"01-0007.jpg","mimeType":"image/jpeg","width":240,"height":426},
        {"type":"text","text":"**0:31** đoạn kết"}]}
    ]}
    """#
    static let confirmation = #"""
    {"questions":[{"id":"confirm","sessionKey":"agent:main:inbox-abc123def0","createdAtMs":1,"expiresAtMs":4102444800000,"status":"pending","questions":[{"questionId":"confirm_ticket","header":"Xác nhận","question":"Tạo task TickTick “Xem triển lãm” vào thứ Bảy?","options":[{"label":"OK"},{"label":"Hủy"}]}]}]}
    """#
    static let youtube = #"{"provider":"youtube","kind":"video","src":"https://www.youtube-nocookie.com/embed/aqz-KE-bpKQ?playsinline=1&rel=0&enablejsapi=1","portrait":false}"#
    static func viewer(_ embed: String) -> String {
        #"{"ok":true,"result":{"embed":\#(embed)}}"#
    }

    var viewer = #"{"ok":true,"result":{"embed":null,"code":"private","reason":"Nội dung này riêng tư hoặc không cho nhúng, cần mở bằng link."}}"#
    var attachments: [String] = []
    var chatPages: [String] = []
    var workPage = InboxFixture.work
    var questions = #"{"questions":[]}"#
    var calls: [(String, InboxAPI.Params)] = []
    var actions: [String] {
        self.calls.compactMap { $0.1["actionId"]?.value as? String }
    }

    var api: InboxAPI {
        InboxAPI { method, params in
            self.calls.append((method, params))
            let result: String
            switch method {
            case "plugins.sessionAction":
                #expect(params["pluginId"]?.value as? String == "lana-inbox")
                let payload = try #require(params["payload"]?.value as? InboxAPI.Params)
                switch params["actionId"]?.value as? String {
                case "screen.list":
                    result = payload["tab"]?.value as? String == "work" ? self.workPage : Self.history
                case "screen.session":
                    result = #"{"ok":true,"result":{"sessionKey":"agent:main:inbox-abc123def0","label":"Lịch"}}"#
                case "screen.viewer": result = self.viewer
                case "screen.attachment":
                    if self.attachments.isEmpty {
                        result = #"{"ok":true,"result":{"tooLarge":true,"bytes":9000000}}"#
                    } else {
                        result = self.attachments.removeFirst()
                    }
                case "screen.defer":
                    result = #"{"ok":true,"result":{"id":"abc123def0","reviewAfter":2000000000000}}"#
                case "screen.complete":
                    result = #"{"ok":true,"result":{"id":"abc123def0","status":"completed"}}"#
                case "screen.discard": result = #"{"ok":false,"error":"Chưa kiểm được kết quả"}"#
                default: throw InboxError(message: "Unexpected action")
                }
            case "sessions.create", "chat.send": result = "{}"
            case "chat.history": result = self.chatPages.isEmpty ? Self.chat : self.chatPages.removeFirst()
            case "question.list": result = self.questions
            case "question.resolve":
                self.questions = #"{"questions":[]}"#
                let answers = try #require(params["answers"])
                return try JSONEncoder().encode(["status": AnyCodable("answered"), "answers": answers])
            default: throw InboxError(message: "Unexpected method")
            }
            return Data(result.utf8)
        }
    }
}

@MainActor
@Suite(.testWaitLimit)
struct PoseidonInboxTests {
    private let fixture = InboxFixture()
    private let inbox = PoseidonInbox()

    @Test func `count is independent of page size`() async {
        self.fixture.workPage = InboxFixture.work.replacingOccurrences(of: #""work":5"#, with: #""work":143"#)
        await self.inbox.connect(self.fixture.api)
        #expect(self.inbox.count == 143)
        #expect(self.inbox.rows.count == 5)
    }

    @Test func `work filters and pending actions`() async throws {
        await self.inbox.connect(self.fixture.api)
        let items = self.inbox.rows.map(\.item)
        #expect(self.inbox.count == 5)
        #expect(items.first?.reviewDue == true)
        #expect(InboxKind.allCases.map { items.filter($0.matches).count } == [5, 1, 1, 1, 1])
        #expect(items.filter(InboxKind.link.matches).first?.url == "https://example.org")
        let pending = try #require(self.inbox.rows.first(where: { $0.item.pending != nil }))
        #expect(pending.item.pending?.text == "Chờ xác nhận")
        #expect(pending.actions == [.discuss])
        #expect(self.inbox.rows.first?.actions == [.link, .save, .task, .later, .discuss, .discard])
    }

    @Test func `history filters by outcome`() async {
        self.inbox.history = true
        await self.inbox.connect(self.fixture.api)
        #expect(self.inbox.count == 5)
        #expect(self.inbox.past.first?.outcomeText == "Đã tạo task TickTick")
        #expect(InboxOutcome.allCases.map { self.inbox.past.filter($0.matches).map(\.id) } ==
            [["a", "b", "c", "d"], ["a"], ["b"], ["c"], ["d"]])
    }

    @Test func `next monday always means next week`() throws {
        let formatter = ISO8601DateFormatter()
        let expected = try #require(formatter.date(from: "2027-01-04T02:00:00Z"))
        for days in 1...7 {
            let sameLocalHour = expected.addingTimeInterval(-86400 * Double(days))
            #expect(InboxReminder.monday.date(from: sameLocalHour) == expected)
        }
    }

    @Test func `vietnam dates across year boundary`() throws {
        let formatter = ISO8601DateFormatter()
        let early = try #require(formatter.date(from: "2026-12-30T17:01:00Z"))
        let evening = try #require(formatter.date(from: "2026-12-31T13:00:00Z"))
        #expect(InboxReminder.tonight.date(from: early) == evening)
        #expect(InboxReminder.tonight.date(from: evening) == nil)
        #expect(InboxReminder.tomorrow.date(from: early) == formatter.date(from: "2027-01-01T02:00:00Z"))
    }

    @Test func `exact task and save requests`() async throws {
        await self.inbox.connect(self.fixture.api)
        let row = try #require(self.inbox.rows.first)
        #expect(row.task.title == row.item.title)
        row.task.title = "Đi xem"
        for choice in InboxDeadline.allCases {
            row.task.deadline = choice
            await row.send(row.task.message, in: self.inbox)
        }
        row.task.custom = "thứ Sáu 9h"
        await row.send(row.task.message, in: self.inbox)
        for category in InboxCategory.allCases {
            await row.send(category.message, in: self.inbox)
        }
        let sends = self.fixture.calls.filter { $0.0 == "chat.send" }.map(\.1)
        #expect(sends.compactMap { $0["message"]?.value as? String } == [
            "Tạo task TickTick cho mục Inbox này: “Đi xem”, hạn hôm nay.",
            "Tạo task TickTick cho mục Inbox này: “Đi xem”, hạn ngày mai.",
            "Tạo task TickTick cho mục Inbox này: “Đi xem”, không đặt ngày.",
            "Tạo task TickTick cho mục Inbox này: “Đi xem”, hạn thứ Sáu 9h.",
            "Lưu mục Inbox này vào Karakeep, danh mục References.",
            "Lưu mục Inbox này vào Karakeep, danh mục Knowledge.",
            "Lưu mục Inbox này vào Karakeep, danh mục Ideas.",
        ])
        #expect(Set(sends.compactMap { $0["idempotencyKey"]?.value as? String }).count == 7)
        #expect(sends.allSatisfy { $0["sessionKey"]?.value as? String == "agent:main:inbox-abc123def0" })
        let create = try #require(self.fixture.calls.first { $0.0 == "sessions.create" })
        #expect(create.1["surface"]?.value as? String == "plugin-dock")
        #expect(row.panel == .discuss)
    }

    @Test func `collapse does not call gateway or clear discussion`() async throws {
        await self.inbox.connect(self.fixture.api)
        let row = try #require(self.inbox.rows.first)
        self.inbox.toggle(row.id)
        row.toggle(.discuss)
        await row.observe(in: self.inbox)
        #expect(row.messages.map(\.user) == [true, false])
        let before = self.fixture.calls.count
        let lines = row.messages
        row.draft = "Mai"
        row.toggle(.discuss)
        self.inbox.toggle(row.id)
        #expect(row.panel == nil && self.inbox.expanded == nil)
        #expect(row.messages == lines && row.draft == "Mai")
        #expect(self.fixture.calls.count == before)
    }

    @Test func `confirm and refresh use server result`() async throws {
        await self.inbox.connect(self.fixture.api)
        let row = try #require(self.inbox.rows.first)
        row.toggle(.discard)
        row.panel = nil
        await row.confirm(.discard, in: self.inbox)
        #expect(self.fixture.actions == ["screen.list"])
        row.toggle(.discard)
        await row.confirm(.now, in: self.inbox)
        #expect(self.fixture.actions == ["screen.list"])
        await row.confirm(.discard, in: self.inbox)
        #expect(row.error == "Chưa kiểm được kết quả")
        #expect(self.inbox.rows.first === row)
        row.panel = .later
        await row.confirm(.later, in: self.inbox, until: Date(timeIntervalSince1970: 2_000_000_000))
        #expect(self.fixture.actions == ["screen.list", "screen.discard", "screen.list", "screen.defer", "screen.list"])
        #expect(self.inbox.rows.first === row)
    }

    @Test func `only confirming do now completes an item and refreshing can revoke the action`() async throws {
        self.fixture.workPage = InboxFixture.work.replacingOccurrences(of: "open_link", with: "do_now")
        await self.inbox.connect(self.fixture.api)
        let row = try #require(self.inbox.rows.first)
        row.toggle(.now)
        row.panel = nil
        await row.confirm(.now, in: self.inbox)
        #expect(self.fixture.actions == ["screen.list"])
        row.toggle(.now)
        await row.confirm(.now, in: self.inbox)
        #expect(self.fixture.actions == ["screen.list", "screen.complete", "screen.list"])
        row.toggle(.now)
        self.fixture.workPage = InboxFixture.work
        await self.inbox.refresh()
        #expect(row.panel == nil)
        await row.confirm(.now, in: self.inbox)
        #expect(self.fixture.actions.last == "screen.list")
    }

    @Test func `losing the connection keeps the open discussion and the draft`() async throws {
        await self.inbox.connect(self.fixture.api, gateway: "home")
        let row = try #require(self.inbox.rows.first)
        self.inbox.expanded = row.id
        row.toggle(.discuss)
        await row.observe(in: self.inbox)
        row.draft = "Đoạn kết"
        let lines = row.messages
        #expect(!lines.isEmpty)
        await self.inbox.connect(nil, gateway: "home")
        #expect(self.inbox.rows.first === row && row.messages == lines)
        let fresh = InboxFixture()
        await self.inbox.connect(fresh.api, gateway: "home")
        #expect(self.inbox.rows.first === row)
        #expect(self.inbox.expanded == row.id && row.panel == .discuss && row.draft == "Đoạn kết")
        await row.send("Nói tiếp", in: self.inbox)
        #expect(fresh.calls.contains { $0.0 == "chat.send" })
        #expect(!self.fixture.calls.contains { $0.0 == "chat.send" })
        await self.inbox.connect(fresh.api, gateway: "other")
        #expect(self.inbox.rows.first !== row && self.inbox.expanded == nil)
    }

    @Test func `the same item twice is one row, not a crash`() async {
        self.fixture.workPage = InboxFixture.work.replacingOccurrences(of: #""id":"2""#, with: #""id":"3""#)
        await self.inbox.connect(self.fixture.api)
        await self.inbox.refresh()
        #expect(self.inbox.rows.map(\.id) == ["abc123def0", "3", "4", "5"])
    }

    @Test func `pictures stay between the words that explain them`() async throws {
        await self.inbox.connect(self.fixture.api)
        let row = try #require(self.inbox.rows.first)
        let id = InboxFixture.picture
        self.fixture.chatPages = [InboxFixture.pictures]
        await row.observe(in: self.inbox)
        #expect(row.messages.last?.parts == [
            .text("**0:07** mở đầu"),
            .image(id: id, alt: "01-0007.jpg", size: CGSize(width: 240, height: 426)),
            .text("**0:31** đoạn kết"),
        ])
        let shown = PoseidonInboxDiscussion.marked("## Đánh giá\n| Nội dung | Mức |\n|---|---|\n- một\nhai - ba")
        #expect(String(shown.characters) == "Đánh giá\n• Nội dung · Mức\n• một\nhai - ba")
        #expect(String(PoseidonInboxDiscussion.marked("**0:07** mở đầu\nhai").characters) == "0:07 mở đầu\nhai")
    }

    @Test func `a mismatched dock cannot receive the message`() async throws {
        await self.inbox.connect(self.fixture.api)
        let row = try #require(self.inbox.rows.last)
        await row.send("Xem giúp", in: self.inbox)
        #expect(row.error != nil)
        #expect(!self.fixture.calls.contains { $0.0 == "sessions.create" || $0.0 == "chat.send" })
    }

    @Test func `attachment and too large`() async throws {
        await self.inbox.connect(self.fixture.api)
        let audio = try #require(self.inbox.rows.first { $0.item.kind == "audio" })
        await #expect(throws: InboxError.self) { try await audio.media(.audio) }
        let params = try #require(self.fixture.calls.last?.1["payload"]?.value as? InboxAPI.Params)
        #expect(params["idx"]?.value as? Int == 3)
        let data = Data(#"{"name":"a.png","mime":"image/png","bytes":1,"offset":0,"next":null,"base64":"AQ=="}"#.utf8)
        let file = try JSONDecoder().decode(InboxAPI.Attachment.self, from: data)
        #expect(try file.data() == Data([1]))
    }

    @Test func `joins chunks and rejects repeated offsets`() async throws {
        await self.inbox.connect(self.fixture.api)
        let photo = try #require(self.inbox.rows.first { $0.item.kind == "photo" })
        let first = #"{"ok":true,"result":{"name":"a.png","mime":"image/png","bytes":3,"offset":0,"next":1,"base64":"AQ=="}}"#
        let last = #"{"ok":true,"result":{"name":"a.png","mime":"image/png","bytes":3,"offset":1,"next":null,"base64":"AgM="}}"#
        self.fixture.attachments = [first, last]
        #expect(try await photo.media(.photo) == Data([1, 2, 3]))
        let offsets = self.fixture.calls
            .compactMap { ($0.1["payload"]?.value as? InboxAPI.Params)?["offset"]?.value as? Int }
        #expect(offsets == [0, 1])
        self.fixture.attachments = [first, first]
        await #expect(throws: InboxError.self) { try await photo.media(.photo) }
    }

    @Test(arguments: ["OK", "Hủy"])
    func `answers confirmation by label`(_ label: String) async throws {
        await self.inbox.connect(self.fixture.api)
        let row = try #require(self.inbox.rows.first)
        self.fixture.questions = InboxFixture.confirmation
        let read = Task { await row.observe(in: self.inbox) }
        defer { read.cancel() }
        try await TestWait.observed("confirmation loaded") { !row.questions.isEmpty }
        let card = try #require(row.questions.first)
        await row.choose(label, for: card, in: self.inbox)
        let resolves = self.fixture.calls.filter { $0.0 == "question.resolve" }
        #expect(resolves.count == 1)
        #expect(resolves.first?.1["answers"] == AnyCodable(["answers": ["confirm_ticket": [label]]]))
        #expect(self.fixture.actions.last == "screen.list")
        #expect(card.status() == .answered)
    }

    @Test func `refreshes history and list when run ends`() async throws {
        await self.inbox.connect(self.fixture.api)
        let row = try #require(self.inbox.rows.first)
        self.fixture.chatPages = [
            #"{"sessionKey":"agent:main:inbox-abc123def0","messages":[],"sessionInfo":{"hasActiveRun":true}}"#,
        ]
        await row.observe(in: self.inbox)
        #expect(!row.running)
        #expect(row.messages.count == 2)
        #expect(self.fixture.actions == ["screen.list", "screen.session", "screen.list"])
    }

    @Test func `resolves only this dock question by value`() async throws {
        await self.inbox.connect(self.fixture.api)
        let row = try #require(self.inbox.rows.first)
        self.fixture.questions = #"""
        {"questions":[
         {"id":"a","sessionKey":"agent:main:main","createdAtMs":1,"expiresAtMs":4102444800000,"status":"pending","questions":[{"questionId":"x","header":"","question":"Other","options":[]}]},
         {"id":"b","sessionKey":"agent:main:inbox-abc123def0","createdAtMs":1,"expiresAtMs":4102444800000,"status":"pending","questions":[{"questionId":"choice","header":"","question":"Đồng ý?","options":[{"label":"Có","value":"yes"}]}]}
        ]}
        """#
        let read = Task { await row.observe(in: self.inbox) }
        defer { read.cancel() }
        try await TestWait.observed("question loaded") { !row.questions.isEmpty }
        let card = try #require(row.questions.first)
        #expect(row.questions.count == 1 && card.id == "b")
        card.toggleOption(questionID: "choice", value: "yes")
        await row.answer(card, in: self.inbox)
        let resolve = try #require(self.fixture.calls.first { $0.0 == "question.resolve" })
        #expect(resolve.1["id"]?.value as? String == "b")
        #expect(resolve.1["answers"] == AnyCodable(["answers": ["choice": ["yes"]]]))
        #expect(card.status() == .answered)
    }
}
