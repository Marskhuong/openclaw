import Foundation
import OpenClawKit
import Testing
@testable import OpenClaw

@Suite(.serialized)
@MainActor
struct PoseidonNotificationOpenerTests {
    @Test func `the reopen event after a click does not lose the thread`() async throws {
        let server = try await DashboardHTTPFixture.start(
            html: """
            <!doctype html><html><body><script>
            window.routes = [];
            window.addEventListener('openclaw:native-navigate', event => {
              window.routes.push(event.detail.path); event.preventDefault();
            });
            </script></body></html>
            """, contentSecurityPolicy: "default-src 'none'; script-src 'unsafe-inline'")
        defer { server.stop() }
        let gate = DashboardWindowOwnershipPresentationGate()
        let endpoint = GatewayConnection.EndpointSnapshot(
            config: (url: server.websocketURL(), token: "fixture", password: nil), routeAuthority: nil)
        let manager = DashboardManager._testMake(primaryEndpointProvider: { _ in
            await gate.waitForRelease()
            return endpoint
        })
        defer { manager.close() }

        var results: [Bool] = []
        let click = Task {
            await PoseidonNotificationOpener.openUntilSettled(pause: .milliseconds(20), isCurrent: { true }) {
                let result = await manager.show(atPath: "/chat/main/~key/topic", target: .primary)
                if case .success = result { results.append(true) } else { results.append(false) }
                return result
            }
        }
        await gate.waitUntilRequested()
        manager.presentDashboard() // what the app does on macOS's reopen event
        await gate.release()
        await click.value

        #expect(results.first == false) // upstream alone drops the navigation
        #expect(results.last == true)
        let window = try #require(manager._testController())
        try await TestWait.state("the clicked thread") {
            try await (window.webView.evaluateJavaScript("window.routes") as? [String])?.last == "/chat/main/~key/topic"
        }
    }

    @Test func `a click that starts the app waits until pages can open`() throws {
        let id = PoseidonThreadLink.notificationIdentifier(
            paramsJSON: #"{"title":"a","body":"b","sessionKey":"agent:main:main"}"#)
        PoseidonNotificationOpener.open(notificationIdentifier: id)
        #expect(PoseidonNotificationOpener.wasClicked)
        var opened: [String] = []
        #expect(PoseidonNotificationOpener.openWaiting { opened.append($0) })
        #expect(opened == [id])
        #expect(!PoseidonNotificationOpener.openWaiting { opened.append($0) })
        #expect(opened == [id])
    }

    @Test func `a newer click and a real error both end the attempts`() async {
        var calls = 0
        await PoseidonNotificationOpener.openUntilSettled(pause: .zero, isCurrent: { calls < 2 }) {
            calls += 1
            return .failure(CancellationError())
        }
        #expect(calls == 2)
        await PoseidonNotificationOpener.openUntilSettled(pause: .zero, isCurrent: { true }) {
            calls += 1
            return .failure(URLError(.badURL))
        }
        #expect(calls == 3)
    }
}
