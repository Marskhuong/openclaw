import Foundation
import OpenClawKit
import Testing
@testable import OpenClaw

@MainActor
@Suite(.serialized)
struct PoseidonResumeTests {
    private let target = "agent:main:dashboard:last"
    private let inbox = PoseidonInbox()

    private func connected() -> NodeAppModel {
        let app = NodeAppModel(audioAdmissionInitiallyAllowed: false)
        app.enterAppleReviewDemoMode()
        return app
    }

    private func last(_ age: Double) -> PoseidonResume.Last {
        .init(sessionKey: self.target, ageMs: age)
    }

    @Test func `the app starts on the last thread, once`() async {
        let app = self.connected(), resume = PoseidonResume()
        await resume.resume(app, inbox: self.inbox) { self.last(86_400_000) }
        #expect(app.chatSessionKey == self.target)
        app.openChat(sessionKey: "agent:main:dashboard:other")
        await resume.resume(app, inbox: self.inbox) { self.last(0) } // a reconnect, not a start
        #expect(app.chatSessionKey == "agent:main:dashboard:other")
    }

    @Test func `a last thread that is gone opens Home`() async {
        let app = self.connected()
        app.openChat(sessionKey: "agent:main:dashboard:deleted")
        let resume = PoseidonResume(), home = app.mainSessionKey
        resume.leave(app, at: .now - .seconds(60)) // as left before; a start takes the same answer
        await resume.resume(app, inbox: self.inbox) { nil }
        resume.leave(app, at: .now - .seconds(60))
        await resume.resume(app, inbox: self.inbox) { .init(sessionKey: "agent:main:main", ageMs: 30000) }
        #expect(app.chatSessionKey == home || app.chatSessionKey == "agent:main:main")
        let fresh = self.connected()
        await PoseidonResume().resume(fresh, inbox: self.inbox) { .init(sessionKey: "agent:main:main", ageMs: 86_400_000) }
        #expect(fresh.chatSessionKey == fresh.mainSessionKey || fresh.chatSessionKey == "agent:main:main")
    }

    @Test func `it waits for the Gateway and starts again after a dropped connection`() async throws {
        let app = NodeAppModel(audioAdmissionInitiallyAllowed: false), resume = PoseidonResume()
        let first = Task { await resume.resume(app, inbox: self.inbox) { self.last(0) } }
        try await Task.sleep(for: .milliseconds(300))
        first.cancel()
        await first.value
        #expect(app.openChatRequestID == 0)
        app.enterAppleReviewDemoMode()
        await resume.resume(app, inbox: self.inbox) { self.last(0) }
        #expect(app.chatSessionKey == self.target)
    }

    @Test func `a chat or a notification opened meanwhile wins, and no answer changes nothing`() async {
        let app = self.connected(), resume = PoseidonResume()
        await resume.resume(app, inbox: self.inbox) {
            app.openChat(sessionKey: "agent:main:dashboard:tapped")
            return self.last(0)
        }
        #expect(app.chatSessionKey == "agent:main:dashboard:tapped")
        let home = self.connected(), before = home.chatSessionKey
        await PoseidonResume().resume(home, inbox: self.inbox) { nil }
        await PoseidonResume().resume(home, inbox: self.inbox) { .init(sessionKey: nil, ageMs: nil) }
        #expect(home.chatSessionKey == before)
        #expect(home.openChatRequestID == 0)
    }

    @Test func `a tapped notification keeps its thread at a cold start`() async throws {
        let id = PoseidonThreadLink.notificationIdentifier(
            paramsJSON: #"{"title":"a","body":"b","sessionKey":"agent:main:dashboard:tapped"}"#)
        let app = self.connected()
        PoseidonNotificationOpener.open(notificationIdentifier: id, model: { app })
        await PoseidonResume().resume(app, inbox: self.inbox) { self.last(0) }
        try await Task.sleep(for: .milliseconds(600))
        #expect(app.chatSessionKey == "agent:main:dashboard:tapped")
        #expect(!PoseidonNotificationOpener.isOpening)
    }

    @Test func `back in the app it moves only for a message written elsewhere meanwhile`() async {
        let app = self.connected(), resume = PoseidonResume()
        await resume.resume(app, inbox: self.inbox) { nil }
        app.openChat(sessionKey: "agent:main:dashboard:reading")
        resume.leave(app, at: .now - .seconds(60))
        await resume.resume(app, inbox: self.inbox) { self.last(90000) }
        #expect(app.chatSessionKey == "agent:main:dashboard:reading")
        resume.leave(app, at: .now - .seconds(60))
        self.inbox.presented = true
        await resume.resume(app, inbox: self.inbox) { self.last(30000) }
        #expect(app.chatSessionKey == self.target)
        #expect(!self.inbox.presented)
    }

    @Test func `words being written in the Inbox stay on screen`() async throws {
        let app = self.connected(), resume = PoseidonResume()
        await resume.resume(app, inbox: self.inbox) { nil }
        await self.inbox.connect(InboxFixture().api)
        self.inbox.presented = true
        try #require(self.inbox.rows.first).draft = "đang viết"
        resume.leave(app, at: .now - .seconds(60))
        await resume.resume(app, inbox: self.inbox) { self.last(30000) }
        #expect(self.inbox.presented)
        #expect(app.openChatRequestID == 0)
    }

    @Test func `a task being edited stays, and a panel stays when the chat behind it is already the one`() async throws {
        let app = self.connected(), resume = PoseidonResume()
        await resume.resume(app, inbox: self.inbox) { nil }
        await self.inbox.connect(InboxFixture().api)
        self.inbox.presented = true
        let row = try #require(self.inbox.rows.first)
        row.task.custom = "thứ Bảy"
        resume.leave(app, at: .now - .seconds(60))
        await resume.resume(app, inbox: self.inbox) { self.last(30000) }
        #expect(self.inbox.presented)
        row.task.custom = ""
        app.openChat(sessionKey: self.target)
        resume.leave(app, at: .now - .seconds(60))
        await resume.resume(app, inbox: self.inbox) { self.last(30000) }
        #expect(self.inbox.presented)
    }

    @Test func `a message written after coming back does not move the app`() async {
        let app = self.connected(), resume = PoseidonResume()
        await resume.resume(app, inbox: self.inbox) { nil }
        resume.leave(app, at: .now - .seconds(60))
        await resume.resume(app, inbox: self.inbox) {
            try? await Task.sleep(for: .milliseconds(400))
            return self.last(10)
        }
        #expect(app.openChatRequestID == 0)
    }
}
