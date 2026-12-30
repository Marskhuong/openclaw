import OpenClawKit
import UserNotifications

/// Poseidon: a tap on a notification that names a thread opens it in the app.
@MainActor
enum PoseidonNotificationOpener {
    private static var pending: Task<Void, Never>?

    static func isThreadNotification(_ notification: UNNotification) -> Bool {
        PoseidonThreadLink(notificationIdentifier: notification.request.identifier) != nil
    }

    /// The tap can launch the app: the chat opens once the app has its Gateway and has restored its last chat,
    /// unless another chat was opened meanwhile.
    static func open(_ response: UNNotificationResponse, model: @escaping @MainActor () -> NodeAppModel?) {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        self.open(notificationIdentifier: response.notification.request.identifier, model: model)
    }

    static func open(
        notificationIdentifier: String,
        timeout: Duration = .seconds(60),
        model: @escaping @MainActor () -> NodeAppModel?)
    {
        guard let link = PoseidonThreadLink(notificationIdentifier: notificationIdentifier) else { return }
        self.pending?.cancel()
        self.pending = Task {
            let deadline = ContinuousClock.now + timeout
            var opened = model()?.openChatRequestID
            while !Task.isCancelled, ContinuousClock.now < deadline {
                if let model = model() {
                    guard model.openChatRequestID == opened ?? model.openChatRequestID else { return }
                    opened = model.openChatRequestID
                    if model.connectedGatewayID != nil, model.gatewayConnected,
                       model.chatSessionRoutingRestoreTask == nil
                    {
                        model.openChat(sessionKey: link.sessionKey)
                        return
                    }
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }
}
