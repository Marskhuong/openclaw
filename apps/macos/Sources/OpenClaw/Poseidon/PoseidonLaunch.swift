import Foundation

/// Poseidon: opening the app from the Dock, Spotlight or Finder shows its window at the first click (PO brief
/// 0201-1140).
/// Upstream is a menu bar app and only prepares the window. Started by the login script it stays in the background,
/// and a clicked notification opens its own thread.
@MainActor
enum PoseidonLaunch {
    static func opensDashboard(
        _ plan: AppLaunchRuntimePlan,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        notificationClicked: Bool = PoseidonNotificationOpener.wasClicked) -> Bool
    {
        plan.allowsAutomaticPresentation && plan.allowsActivation &&
            environment["POSEIDON_BACKGROUND_LAUNCH"] == nil && !notificationClicked
    }
}
