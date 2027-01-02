import Foundation
import SwiftUI
import UIKit
import XCTest
@testable import OpenClaw
@testable import OpenClawChatUI

/// PO brief 0201-2239: a chat opens at its newest message, on a slow line too, and a reader is left alone.
@MainActor
final class PoseidonChatOpenLatestTests: XCTestCase {
    private var window: UIWindow!
    private weak var previous: UIWindow?
    private let history = SlowHistory()

    override func tearDown() async throws {
        self.window?.isHidden = true
        self.window?.rootViewController = nil
        self.previous?.makeKeyAndVisible()
    }

    private func show(_ key: String, cache: (any OpenClawChatTranscriptCache)? = nil) throws -> OpenClawChatViewModel {
        let model = OpenClawChatViewModel(sessionKey: key, transport: self.history, transcriptCache: cache)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        self.previous = scene.windows.first(where: \.isKeyWindow)
        self.window = UIWindow(windowScene: scene)
        self.window.rootViewController = UIHostingController(
            rootView: OpenClawChatView(viewModel: model, loadsOnAppear: false))
        self.window.makeKeyAndVisible()
        model.load()
        return model
    }

    private func list(in view: UIView? = nil) -> UICollectionView? {
        let view: UIView = view ?? self.window
        if let collection = view as? UICollectionView, collection.bounds.height > 300 { return collection }
        return view.subviews.lazy.compactMap { self.list(in: $0) }.first
    }

    private func below() -> CGFloat {
        guard let list = self.list() else { return .infinity }
        return list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom - list.contentOffset.y
    }

    private func settle(_ seconds: Double = 1.2) async throws {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            try await Task.sleep(for: .milliseconds(30))
        }
    }

    private func assertLatest(_ model: OpenClawChatViewModel, _ key: String, _ step: String) async throws {
        for _ in 0..<150 where model.sessionKey != key || model.isLoading || model.messages.count < 80 {
            try await Task.sleep(for: .milliseconds(30))
        }
        try await self.settle()
        XCTAssertEqual(model.sessionKey, key, step)
        let list = try XCTUnwrap(self.list(), step)
        XCTAssertGreaterThan(list.contentSize.height, list.bounds.height * 3, step)
        XCTAssertLessThanOrEqual(self.below(), 2, step)
        let last = (0..<list.numberOfSections).last { list.numberOfItems(inSection: $0) > 0 } ?? 0
        let shown = list.indexPathsForVisibleItems.filter { $0.section == last }.map(\.item).max() ?? -1
        XCTAssertGreaterThanOrEqual(shown, list.numberOfItems(inSection: last) - 2, step)
    }

    /// A finger moves the list: the delegate calls UIKit makes for a real drag.
    private func readOld() async throws {
        let list = try XCTUnwrap(self.list())
        let reader = try XCTUnwrap(self.reader(in: self.window))
        list.delegate?.scrollViewWillBeginDragging?(list)
        reader.setMode(nil)
        list.setContentOffset(CGPoint(x: 0, y: list.contentOffset.y - 2500), animated: false)
        try await self.settle(0.3)
        reader.readerSettled()
        XCTAssertGreaterThan(self.below(), 1000)
    }

    private func reader(in view: UIView) -> ChatReadingPosition? {
        if let marker = view as? ChatReadingPosition.Marker { return marker.owner }
        return view.subviews.lazy.compactMap { self.reader(in: $0) }.first
    }

    func testOpenSwitchAndReopen() async throws {
        let a = "agent:main:long-a", b = "agent:main:long-b"
        let model = try self.show(a)
        defer { model.detachTransport() }
        try await self.assertLatest(model, a, "open A")
        try await self.readOld()
        try await self.settle(0.6)
        XCTAssertGreaterThan(self.below(), 1000, "a reader is left alone")
        model.syncSession(to: b)
        try await self.assertLatest(model, b, "switch to B")
        try await self.readOld()
        model.syncSession(to: a)
        try await self.assertLatest(model, a, "back to A")
    }

    /// The phone's own copy shows first; the newer rows that arrive later are where the chat must end up.
    func testCachedCopyThenNewerMessages() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let databases = try OpenClawClientDatabases(directoryURL: directory)
        let a = "agent:main:long-a", b = "agent:main:long-b"
        let model = try self.show(a, cache: databases.store(gatewayID: "open-latest"))
        defer { model.detachTransport() }
        try await self.assertLatest(model, a, "open A")
        model.syncSession(to: b)
        try await self.assertLatest(model, b, "open B")
        try await self.readOld()
        await self.history.setDelay(1.2)
        await self.history.setCount(110)
        model.syncSession(to: a)
        try await self.settle(0.8)
        XCTAssertEqual(model.sessionKey, a)
        XCTAssertLessThanOrEqual(self.below(), 2, "the phone's copy, before the Gateway answers")
        for _ in 0..<100 where !(model.messages.last?.transcriptMessageID?.hasSuffix("-109") ?? false) {
            try await Task.sleep(for: .milliseconds(30))
        }
        XCTAssertEqual(model.messages.last?.transcriptMessageID, "\(a)-109")
        try await self.assertLatest(model, a, "newer rows")
    }

    func testPickedAgainInTheList() async throws {
        let a = "agent:main:long-a"
        let model = try self.show(a)
        defer { model.detachTransport() }
        try await self.assertLatest(model, a, "open A")
        try await self.readOld()
        model.syncSession(to: a)
        try await self.settle(0.5)
        XCTAssertGreaterThan(self.below(), 1000, "the same session alone moves nobody")
        PoseidonOpenLatest.show(model)
        try await self.assertLatest(model, a, "picked again")
        try await self.readOld()
    }

    /// Another screen replaced the chat and the chat comes back for the same session.
    func testScreenBuiltAgain() async throws {
        let a = "agent:main:long-a"
        let model = try self.show(a)
        defer { model.detachTransport() }
        try await self.assertLatest(model, a, "open A")
        try await self.readOld()
        self.window.rootViewController = UIHostingController(rootView: Text("Inbox"))
        try await self.settle(0.3)
        self.window.rootViewController = UIHostingController(
            rootView: OpenClawChatView(viewModel: model, loadsOnAppear: false))
        try await self.assertLatest(model, a, "back on A")
    }

    func testSlowHistory() async throws {
        let a = "agent:main:long-a", b = "agent:main:long-b"
        await self.history.setDelay(1.5)
        let model = try self.show(a)
        defer { model.detachTransport() }
        try await self.assertLatest(model, a, "slow A")
        try await self.readOld()
        model.syncSession(to: b)
        try await self.assertLatest(model, b, "slow B")
    }
}

private actor SlowHistory: OpenClawChatTransport {
    private var delay = 0.0
    func setDelay(_ value: Double) {
        self.delay = value
    }

    private var count = 80
    func setCount(_ value: Int) {
        self.count = value
    }

    func requestHistory(sessionKey: String) async throws -> OpenClawChatHistoryPayload {
        if self.delay > 0 { try await Task.sleep(for: .seconds(self.delay)) }
        let messages = (0..<self.count).map { index -> [String: Any] in
            let filler = String(repeating: "One line of a long conversation that wraps. ", count: 1 + (index * 7) % 13)
            let code = index % 9 == 4 ? "\n\n```\nlet a = 1\nlet b = 2\n```\n\n- one\n- two\n- three" : ""
            return [
                "role": index.isMultiple(of: 2) ? "user" : "assistant",
                "content": [["type": "text", "text": "\(sessionKey) \(index). \(filler)\(code)"]],
                "timestamp": 1_800_000_000_000 + Double(index) * 1000,
                "__openclaw": ["id": "\(sessionKey)-\(index)", "seq": index],
            ]
        }
        let data = try JSONSerialization.data(withJSONObject: [
            "sessionKey": sessionKey, "sessionId": "id-\(sessionKey)", "messages": messages,
        ])
        return try JSONDecoder().decode(OpenClawChatHistoryPayload.self, from: data)
    }

    func sendMessage(
        sessionKey _: String,
        message _: String,
        thinking _: String,
        idempotencyKey: String,
        attachments _: [OpenClawChatAttachmentPayload]) async throws -> OpenClawChatSendResponse
    {
        OpenClawChatSendResponse(runId: idempotencyKey, status: "ok")
    }

    func requestHealth(timeoutMs _: Int) async throws -> Bool {
        true
    }

    nonisolated func events() -> AsyncStream<OpenClawChatTransportEvent> {
        AsyncStream { _ in }
    }
}
