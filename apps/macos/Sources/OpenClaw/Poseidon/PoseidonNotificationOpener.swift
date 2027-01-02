import Foundation
import OpenClawKit

/// Poseidon: a click on a notification that names a thread opens it in the app.
@MainActor
enum PoseidonNotificationOpener {
    private static var latestClick = UUID()
    /// A click opened a thread since the app started: the start itself must not raise another page over it.
    private(set) static var wasClicked = false

    static func open(notificationIdentifier: String) {
        guard let link = PoseidonThreadLink(notificationIdentifier: notificationIdentifier) else { return }
        self.wasClicked = true
        guard !AppStateStore.shared.nativeExperienceEnabled,
              let path = WebChatRoute.dashboardPath(sessionKey: link.sessionKey, agentID: nil)
        else {
            AppNavigationActions.openChat(sessionKey: link.sessionKey)
            return
        }
        AppActivation.shared.activate()
        let click = UUID()
        self.latestClick = click
        Task {
            await self.openUntilSettled(isCurrent: { self.latestClick == click }) {
                await DashboardManager.shared.show(atPath: path, target: .primary)
            }
        }
    }

    /// macOS follows a notification click with a "reopen" event, and the app answers it by raising the
    /// dashboard, which silently cancels the navigation this click just started. Open again until it holds.
    static func openUntilSettled(
        attempts: Int = 8,
        pause: Duration = .milliseconds(250),
        isCurrent: () -> Bool,
        show: () async -> Result<Void, Error>) async
    {
        for attempt in 1...attempts {
            guard isCurrent() else { return }
            guard case let .failure(error) = await show(), error is CancellationError,
                  attempt < attempts else { return }
            try? await Task.sleep(for: pause)
        }
    }
}
