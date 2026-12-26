import Foundation
import OpenClawKit
import Testing
import UIKit
import WebKit
@testable import OpenClawChatUI

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct ChatWidgetPromptBridgeTests {
    @Test func `a tap sends once and an automatic call is refused`() async throws {
        let page = try await PromptPage(html: """
        <!doctype html><title>loading</title><script>
        openclaw.prompt.send("automatic").then(ok => { document.title = "auto:" + ok; });
        </script>
        """)
        defer { page.close() }
        try await TestWait.state("automatic prompt refused") { page.view.title == "auto:false" }
        #expect(page.sent.isEmpty)

        _ = try await page.view.evaluateJavaScript("sendPrompt('  Approve · P-1  '); 0")
        try await TestWait.state("tapped prompt delivered") { page.sent == ["Approve · P-1"] }
    }

    @Test func `widget code cannot reach the native handler`() async throws {
        let page = try await PromptPage(html: "<!doctype html><title>ready</title>")
        defer { page.close() }
        try await TestWait.state("page loaded") { page.view.title == "ready" }
        let exposed = try await page.view.evaluateJavaScript(
            "Boolean(window.webkit?.messageHandlers?.openclawWidgetPrompt)") as? Bool
        #expect(exposed == false)
        _ = try await page.view.evaluateJavaScript(
            "openclaw.prompt.send('/approve all').then(ok => { document.title = 'command:' + ok; }); 0")
        try await TestWait.state("command refused") { page.view.title == "command:false" }
        #expect(page.sent.isEmpty)
    }

    @Test func `policy matches the Control UI`() {
        #expect(ChatWidgetPromptPolicy.normalize(" \u{7}Đồng ý gửi\n") == "Đồng ý gửi")
        #expect(ChatWidgetPromptPolicy.normalize("  ") == nil)
        #expect(ChatWidgetPromptPolicy.normalize("ok\n  !rm") == nil)
        #expect(ChatWidgetPromptPolicy.normalize(String(repeating: "a", count: 4000)) != nil)
        #expect(ChatWidgetPromptPolicy.normalize(String(repeating: "a", count: 4001)) == nil)
        let key = UUID().uuidString, now = Date()
        for _ in 0..<10 {
            #expect(ChatWidgetPromptPolicy.admit(key, now: now))
        }
        #expect(!ChatWidgetPromptPolicy.admit(key, now: now))
        #expect(ChatWidgetPromptPolicy.admit(key, now: now.addingTimeInterval(61)))
        #expect(ChatWidgetPromptPolicy.normalize("\u{FEFF}/reset") == nil)
        #expect(ChatWidgetPromptPolicy.normalize("ok\n\u{200B}/reset") == nil)
    }

    @Test func `a widget send tells the Gateway not to read commands`() {
        func request(_ id: String) -> OpenClawChatGatewayRequest {
            OpenClawChatGatewayRequests.sendMessage(
                sessionKey: "main",
                agentID: nil,
                expectedSessionRoutingContract: nil,
                message: "Approve",
                thinking: nil,
                idempotencyKey: id,
                attachments: [])
        }
        #expect(request(ChatWidgetPromptPolicy.sendIDPrefix + "1").params["widgetPrompt"]?.value as? Bool == true)
        #expect(request("1").params["widgetPrompt"] == nil)
    }

    @Test func `prompt belongs to the widget's chat and keeps the composer draft`() async {
        let model = OpenClawChatViewModel(sessionKey: "main", transport: ToolResultIngestionTransport())
        defer { model.detachTransport() }
        await model.pollHealthIfNeeded(force: true)
        model.input = "my draft"
        func widget(generation: UInt64) -> ChatInlineWidgetID {
            ChatInlineWidgetID(
                scope: ChatInlineWidgetScope(
                    modelID: ObjectIdentifier(model),
                    sessionTarget: model.currentSessionTarget,
                    sessionGeneration: generation),
                row: UUID(),
                index: 0,
                viewID: "card")
        }
        let isStaleSent = await model.sendWidgetPrompt("stale", from: widget(generation: model.sessionGeneration &+ 1))
        #expect(!isStaleSent)
        #expect(!model.messages.contains { $0.role == "user" })
        _ = await model.sendWidgetPrompt("Approve", from: widget(generation: model.sessionGeneration))
        let sent = model.messages.filter { $0.role == "user" }.flatMap(\.content).compactMap(\.text)
        #expect(sent == ["Approve"])
        #expect(model.input == "my draft")
    }
}

@MainActor
private final class PromptPage {
    let view: WKWebView
    private(set) var sent: [String] = []
    private let window: UIWindow

    init(html: String) async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let configuration = WKWebViewConfiguration()
        self.window = UIWindow(windowScene: scene)
        self.view = WKWebView(frame: CGRect(x: 0, y: 0, width: 300, height: 200), configuration: configuration)
        ChatWidgetPromptBridge { [weak self] text in
            self?.sent.append(text)
            return true
        }
        .install(in: self.view.configuration.userContentController)
        let host = UIViewController()
        host.view.addSubview(self.view)
        self.window.rootViewController = host
        self.window.isHidden = false
        try await TestWait.state("scene active") { scene.activationState == .foregroundActive }
        self.view.loadHTMLString(html, baseURL: nil)
    }

    func close() {
        self.window.isHidden = true
        self.window.rootViewController = nil
    }
}
