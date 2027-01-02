import OpenClawChatUI
import SwiftUI
import XCTest
@testable import OpenClaw

@MainActor
final class PoseidonInboxSnapshotTests: XCTestCase {
    func testInboxSnapshots() async throws {
        let model = RootSidebarModel()
        let inbox = model.poseidonInbox
        let fixture = InboxFixture()
        await inbox.connect(fixture.api)
        let app = NodeAppModel(audioAdmissionInitiallyAllowed: false)
        let controller = GatewayConnectionController(appModel: app, startDiscovery: false)
        let sidebar = RootSidebar(
            model: model, selectedDestination: .chat, isSidebarVisible: true,
            selectDestination: { _ in }, selectSession: { _ in }, openPagesEditor: {}, openSearch: {})
            .environment(app)
            .environment(controller)
            .frame(width: 330)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(OpenClawBrand.textSecondary.opacity(0.24))
        try await self.snapshot(sidebar, name: "menu-no-work")
        await inbox.workCount.connect(InboxAPI { _, _ in
            Data(#"{"ok":true,"result":{"counts":{"can":64}}}"#.utf8)
        })
        await inbox.ticktickCount.connect(InboxAPI { _, _ in
            Data(#"{"ok":true,"result":{"count":2,"at":1,"now":1,"sessionKey":"x","calls":[]}}"#.utf8)
        })
        try await self.snapshot(sidebar, name: "menu")
        let detail = PoseidonWorkDetail()
        detail.show(true, in: nil)
        let headers = VStack {
            PoseidonWorkHeader(detail: PoseidonWorkDetail()) {}
            PoseidonWorkHeader(detail: detail) {}
            Spacer()
        }
        try await self.snapshot(headers, name: "work-headers")
        let list = PoseidonInboxScreen(inbox: inbox).environment(app).environment(\.scenePhase, .active)
        try await self.snapshot(list, name: "kinds-light", style: .light)
        try await self.snapshot(list, name: "kinds-dark", style: .dark)
        XCTAssertNotNil(InboxKindColors.forKind("link"))
        XCTAssertNotNil(InboxKindColors.forKind("photo"))
        XCTAssertNotNil(InboxKindColors.forKind("audio"))
        XCTAssertNotNil(InboxKindColors.forKind("note"))
        XCTAssertNil(InboxKindColors.forKind("file"))
        let row = try XCTUnwrap(inbox.rows.first)
        inbox.toggle(row.id)
        let screen = PoseidonInboxScreen(inbox: inbox).environment(app).environment(\.scenePhase, .active)
        try await self.snapshot(screen, name: "work")
        row.toggle(.discuss)
        try await self.snapshot(screen, name: "discussion")
        XCTAssertEqual(row.messages.count, 2, row.error ?? fixture.calls.map(\.0).joined(separator: ", "))
        fixture.chatPages = Array(repeating: InboxFixture.pictures, count: 20)
        row.toggle(.discuss)
        row.toggle(.discuss)
        try await self.snapshot(screen, name: "discussion-pictures")
        let listening = OpenClawChatDictationControl(
            phase: .listening, isAvailable: true, partialTranscript: "Lana ơi, nói về đoạn kết", level: 0.6,
            start: { nil }, finish: {}, cancel: {})
        try await self.snapshot(
            PoseidonInboxDictationBar(dictation: InboxDictation(), control: listening).padding(), name: "dictation")
        fixture.chatPages = []
        fixture.questions = InboxFixture.confirmation
        try await self.snapshot(screen, name: "confirmation")
        XCTAssertEqual(row.questions.count, 1)
        inbox.history = true
        inbox.outcome = .ticktick
        try await self.snapshot(screen, name: "history")
        XCTAssertEqual(inbox.past.filter(inbox.outcome.matches).count, 1)
    }

    /// Off by default: `TEST_RUNNER_POSEIDON_DISCUSSION=<file>` with `{"history": <chat.history>, "images": {id:
    /// base64}}`.
    func testRealDiscussionPictures() async throws {
        guard let path = ProcessInfo.processInfo.environment["POSEIDON_DISCUSSION"] else {
            throw XCTSkip("needs a recorded discussion")
        }
        let json = try XCTUnwrap(JSONSerialization
            .jsonObject(with: Data(contentsOf: URL(filePath: path))) as? [String: Any])
        let history = try JSONSerialization.data(withJSONObject: XCTUnwrap(json["history"]))
        let images = try XCTUnwrap(json["images"] as? [String: String])
        let fixture = InboxFixture()
        fixture.chatPages = Array(repeating: String(decoding: history, as: UTF8.self), count: 60)
        let inbox = PoseidonInbox()
        await inbox.connect(fixture.api)
        let row = try XCTUnwrap(inbox.rows.first)
        await row.observe(in: inbox)
        let line = try XCTUnwrap(row.messages.last)
        let shown = line.parts.filter {
            if case .image = $0 {
                true
            } else {
                false
            }
        }
        XCTAssertEqual(shown.count, images.count)
        let app = NodeAppModel(audioAdmissionInitiallyAllowed: false)
        let source = RecordedPictures(images: images.compactMapValues { Data(base64Encoded: $0) })
        for (index, part) in line.parts.enumerated() {
            guard case let .image(id, alt, size) = part else { continue }
            let words = line.parts[..<index].last.flatMap {
                if case let .text(text) = $0 {
                    text
                } else { nil }
            } ?? ""
            let view = VStack(alignment: .leading) {
                Text(PoseidonInboxDiscussion.marked(words)).font(OpenClawType.footnote)
                PoseidonInboxPicture(sessionKey: "k", id: id, alt: alt, size: size) { _ in }
            }.padding().environment(app).environment(\.inboxPictures, source)
            try await self.snapshot(view, name: "real-\(index)")
        }
        row.toggle(.discuss)
        inbox.toggle(row.id)
        row.panel = .discuss
        let screen = PoseidonInboxScreen(inbox: inbox).environment(app).environment(\.scenePhase, .active)
            .environment(\.inboxPictures, source)
        try await self.snapshot(screen, name: "real-screen")
    }

    /// One look on every row: the digits only set the width, and the text size setting changes nothing.
    func testCountBadgesShareOneSize() {
        func size(_ number: Int, _ category: UIContentSizeCategory = .large) -> CGSize {
            var size = CGSize.zero
            UITraitCollection(preferredContentSizeCategory: category).performAsCurrent {
                size = UIHostingController(rootView: PoseidonCountBadge(number: number)).view.intrinsicContentSize
            }
            return size
        }
        XCTAssertEqual(size(19), size(23))
        XCTAssertEqual(size(111), size(120))
        XCTAssertEqual(Set([5, 23, 120, 1200].map { size($0).height }), [16])
        XCTAssertLessThan(size(5).width, size(23).width)
        XCTAssertLessThan(size(23).width, size(120).width)
        XCTAssertEqual(size(23, .extraSmall), size(23))
        XCTAssertEqual(size(23, .accessibilityExtraExtraExtraLarge), size(23))
    }

    func testCountBadgeSnapshots() async throws {
        let model = RootSidebarModel()
        let inbox = model.poseidonInbox
        let app = NodeAppModel(audioAdmissionInitiallyAllowed: false)
        let controller = GatewayConnectionController(appModel: app, startDiscovery: false)
        let sidebar = RootSidebar(
            model: model, selectedDestination: .chat, isSidebarVisible: true,
            selectDestination: { _ in }, selectSession: { _ in }, openPagesEditor: {}, openSearch: {})
            .environment(app)
            .environment(controller)
            .frame(width: 330)
            .frame(maxWidth: .infinity, alignment: .leading)
        for (items, works, tasks) in [(5, 23, 120), (23, 120, 5), (120, 5, 23), (23, 19, 11)] {
            await inbox.connect(InboxAPI { _, _ in
                Data(#"{"ok":true,"result":{"now":1,"counts":{"work":\#(items),"history":0},"items":[]}}"#.utf8)
            })
            await inbox.workCount.connect(InboxAPI { _, _ in
                Data(#"{"ok":true,"result":{"counts":{"can":\#(works)}}}"#.utf8)
            })
            await inbox.ticktickCount.connect(InboxAPI { _, _ in
                Data(#"{"ok":true,"result":{"count":\#(tasks),"at":1,"now":1,"sessionKey":"x","calls":[]}}"#.utf8)
            })
            XCTAssertEqual(
                [inbox.count, inbox.workCount.value, inbox.ticktickCount.value], [items, works, tasks])
            try await self.snapshot(sidebar, name: "badges-\(items)-\(works)-\(tasks)")
        }
        try await self.snapshot(sidebar, name: "badges-dark", style: .dark)
    }

    private func snapshot(
        _ view: some View, name: String, style: UIUserInterfaceStyle = .unspecified) async throws
    {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = style
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(500))
        let png = UIGraphicsImageRenderer(bounds: window.bounds).pngData { _ in
            XCTAssertTrue(window.drawHierarchy(in: window.bounds, afterScreenUpdates: true))
        }
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        self.add(attachment)
    }
}

private struct RecordedPictures: OpenClawChatImageTransport {
    let images: [String: Data]

    func displayImage(
        sessionKey _: String,
        artifactID: String,
        variant _: OpenClawChatImageVariant,
        receive: @escaping @MainActor @Sendable (OpenClawChatImageUpdate) async -> Void) async
    {
        let image = self.images[artifactID].flatMap { UIImage(data: $0)?.cgImage }
        await receive(image.map { .image($0) } ?? .unavailable)
    }
}
