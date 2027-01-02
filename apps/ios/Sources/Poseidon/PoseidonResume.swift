import OpenClawKit
import SwiftUI

/// The app opens on the thread the PO last wrote in, on any device (PO brief 0201-1140).
/// - App start: that thread, unless a notification or the PO already opened a chat.
/// - Back to the app: only when the PO wrote somewhere meanwhile, on another device, and nothing is being written here.
/// The Gateway (plugin `lana-inbox`, `screen.last`) decides which thread it is; without an answer nothing moves.
@MainActor
final class PoseidonResume {
    struct Last: Decodable, Sendable {
        let sessionKey: String?
        let ageMs: Double?
    }

    /// What the PO had opened when the app started or was left; any change means the PO is already going somewhere.
    struct Mark: Equatable {
        let chat, new: Int
    }

    private var started = false
    /// Kept until an answer came, across dropped connections.
    private var left: (at: ContinuousClock.Instant, back: ContinuousClock.Instant?, mark: Mark)?
    private let launch = ContinuousClock.now

    func leave(_ app: NodeAppModel, at: ContinuousClock.Instant = .now) {
        if self.left == nil { self.left = (at, nil, Self.mark(app)) } else { self.left?.back = nil }
    }

    /// Called when the app is in front and each time its Gateway connection is ready.
    func resume(
        _ app: NodeAppModel,
        inbox: PoseidonInbox,
        timeout: Duration = .seconds(30),
        last: @MainActor () async -> Last?) async
    {
        // Connected only long after the start: the PO has been reading here meanwhile.
        if !self.started, self.left == nil, ContinuousClock.now - self.launch > .seconds(60) { self.started = true }
        guard !self.started || self.left != nil else { return }
        if self.left?.back == nil { self.left?.back = .now }
        let left = self.started ? self.left : nil
        let mark = left?.mark ?? Mark(chat: 0, new: 0)
        let deadline = ContinuousClock.now + timeout
        while !Self.ready(app) {
            guard ContinuousClock.now < deadline, await (try? Task.sleep(for: .milliseconds(200))) != nil
            else { return }
        }
        let answer = await last()
        // Cancelled: the connection or the scene changed, and the next call asks again.
        guard !Task.isCancelled else { return }
        self.started = true
        self.left = nil
        guard let key = answer?.sessionKey, let age = answer?.ageMs, Self.mark(app) == mark,
              key != app.chatSessionKey, !PoseidonNotificationOpener.isOpening, !app.talkMode.isEnabled,
              !app.isTalkCaptureActive
        else { return }
        if let left {
            // Written while the app was away: not before it was left, and not after the PO came back to it.
            let sent = ContinuousClock.now - .milliseconds(Int(age))
            guard sent > left.at, sent <= left.back ?? .now, !Self.isWriting(app, inbox: inbox) else { return }
            inbox.presented = false
            inbox.work = false
            inbox.ticktick = false
        }
        app.openChat(sessionKey: key)
    }

    static func mark(_ app: NodeAppModel) -> Mark {
        Mark(chat: app.openChatRequestID, new: app.newChatRequestID)
    }

    private static func ready(_ app: NodeAppModel) -> Bool {
        app.connectedGatewayID != nil && app.gatewayConnected && app.chatSessionRoutingRestoreTask == nil
    }

    private static func isWriting(_ app: NodeAppModel, inbox: PoseidonInbox) -> Bool {
        let inInbox = inbox.presented && inbox.rows.contains { row in
            !row.draft.isBlank || row.task.name != row.item.title.trimmingCharacters(in: .whitespacesAndNewlines) ||
                !row.task.custom.isBlank || row.questions.contains { $0.otherText.values.contains { !$0.isBlank } }
        }
        let chat = app.chatPresentation.viewModel
        return inInbox || chat?.input.isBlank == false || chat?.attachments.isEmpty == false
    }
}

extension String {
    fileprivate var isBlank: Bool {
        self.allSatisfy(\.isWhitespace)
    }
}
