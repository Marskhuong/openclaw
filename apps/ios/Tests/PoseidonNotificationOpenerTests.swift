import Foundation
import OpenClawKit
import Testing
@testable import OpenClaw

@MainActor
struct PoseidonNotificationOpenerTests {
    private let identifier = PoseidonThreadLink.notificationIdentifier(
        paramsJSON: #"{"title":"a","body":"b","sessionKey":"agent:main:dashboard:target"}"#)

    @Test func `a tap waits for the app and its Gateway, then opens the thread`() async throws {
        var ready: NodeAppModel?
        PoseidonNotificationOpener.open(notificationIdentifier: self.identifier, model: { ready })
        try await Task.sleep(for: .milliseconds(300))
        let model = NodeAppModel(audioAdmissionInitiallyAllowed: false)
        ready = model
        try await Task.sleep(for: .milliseconds(500))
        #expect(model.openChatRequestID == 0) // no Gateway yet
        model.enterAppleReviewDemoMode()
        try await self.wait { model.chatSessionKey == "agent:main:dashboard:target" }
        #expect(model.chatSessionKey == "agent:main:dashboard:target")
    }

    @Test func `another chat opened meanwhile wins`() async throws {
        let model = NodeAppModel(audioAdmissionInitiallyAllowed: false)
        PoseidonNotificationOpener.open(notificationIdentifier: self.identifier, model: { model })
        try await Task.sleep(for: .milliseconds(300))
        model.openChat(sessionKey: "agent:main:dashboard:chosen")
        model.enterAppleReviewDemoMode()
        try await Task.sleep(for: .milliseconds(800))
        #expect(model.chatSessionKey != "agent:main:dashboard:target")
    }

    @Test func `other notifications open nothing`() async throws {
        let model = NodeAppModel(audioAdmissionInitiallyAllowed: false)
        model.enterAppleReviewDemoMode()
        let before = model.openChatRequestID
        PoseidonNotificationOpener.open(notificationIdentifier: UUID().uuidString, model: { model })
        try await Task.sleep(for: .milliseconds(400))
        #expect(model.openChatRequestID == before)
    }

    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<50 where !condition() {
            try await Task.sleep(for: .milliseconds(100))
        }
    }
}
