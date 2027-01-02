import Testing
@testable import OpenClaw

@MainActor
struct PoseidonLaunchTests {
    @Test(arguments: [
        ([], [:], false, true),
        ([], ["POSEIDON_BACKGROUND_LAUNCH": "1"], false, false),
        ([], [:], true, false),
        (["--background-only"], [:], false, false),
        (["--no-activate"], [:], false, false),
    ] as [([String], [String: String], Bool, Bool)])
    func `a person opening the app sees its window`(
        arguments: [String], environment: [String: String], clicked: Bool, expected: Bool)
    {
        #expect(PoseidonLaunch.opensDashboard(
            AppLaunchRuntimePlan(arguments: arguments), environment: environment, notificationClicked: clicked) ==
            expected)
    }
}
