import OpenClawKit

/// Poseidon: a click on a notification that names a thread opens it in the app.
@MainActor
enum PoseidonNotificationOpener {
    static func open(notificationIdentifier: String) {
        guard let link = PoseidonThreadLink(notificationIdentifier: notificationIdentifier) else { return }
        AppNavigationActions.openChat(sessionKey: link.sessionKey)
    }
}
