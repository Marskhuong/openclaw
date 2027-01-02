import Foundation
import OpenClawKit
import UserNotifications

/// Poseidon: a click on a notification that names a thread opens it in the app.
@MainActor
enum PoseidonNotificationOpener {
    private static var latestClick = UUID()
    /// A click opened a thread since the app started: the start itself must not raise another page over it.
    private(set) static var wasClicked = false
    private static var isReady = false
    private static var waiting: String?
    private static let launchClick = LaunchClick()

    /// macOS hands over the click that started the app only to a delegate that is there before launching ends. The app
    /// sets its own after the credentials are ready, about two seconds later, and that one then replaces this.
    static func listen() {
        guard PermissionManager.notificationCenterAvailable, !AppLaunchRuntimePlan.current.isElevationHost
        else { return }
        UNUserNotificationCenter.current().delegate = self.launchClick
    }

    /// The app can open pages now. True when a click was waiting for that; its thread is on the way.
    static func openWaiting(open: (String) -> Void = { PoseidonNotificationOpener.open(notificationIdentifier: $0) })
        -> Bool
    {
        self.isReady = true
        guard let identifier = self.waiting else { return false }
        self.waiting = nil
        open(identifier)
        return true
    }

    static func open(notificationIdentifier: String) {
        guard let link = PoseidonThreadLink(notificationIdentifier: notificationIdentifier) else { return }
        self.wasClicked = true
        guard self.isReady else {
            self.waiting = notificationIdentifier
            return
        }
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

private final class LaunchClick: NSObject, UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _: UNUserNotificationCenter,
        willPresent _: UNNotification) async -> UNNotificationPresentationOptions
    {
        [.banner, .list, .sound, .badge]
    }

    nonisolated func userNotificationCenter(
        _: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse) async
    {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let identifier = response.notification.request.identifier
        await MainActor.run { PoseidonNotificationOpener.open(notificationIdentifier: identifier) }
    }
}
