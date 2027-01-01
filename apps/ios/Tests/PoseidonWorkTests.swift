import Foundation
import Testing
import WebKit
@testable import OpenClaw

@MainActor
struct PoseidonWorkTests {
    private let id = "0f8fad5b-d9cb-469f-a165-70867728950e"

    @Test func `only this Gateway's thread links open in the app`() throws {
        let gateway = try #require(URL(string: "https://gateway.example/plugin?plugin=lana-taskfollow"))
        func key(_ text: String) -> String? {
            URL(string: text).flatMap { PoseidonWork.thread(in: $0, gateway: gateway)?.sessionKey }
        }
        #expect(key("https://gateway.example/chat/main/dashboard/\(self.id)") == "agent:main:dashboard:\(self.id)")
        #expect(key("https://other.example/chat/main/dashboard/\(self.id)") == nil)
        #expect(key("http://gateway.example/chat/main/dashboard/\(self.id)") == nil)
        #expect(key("https://gateway.example/chat/main/dashboard/not-a-thread") == nil)
        #expect(key("https://gateway.example/settings") == nil)
    }

    @Test func `the page opens a thread; another origin and a bad key do not`() async throws {
        let origin = try #require(URL(string: "https://gateway.example/plugin"))
        var opened: [String] = []
        func page(at url: URL) async throws -> WKWebView {
            let configuration = WKWebViewConfiguration()
            PoseidonThreadHandler.attach(
                to: configuration.userContentController, url: origin, open: { opened.append($0) })
            let web = WKWebView(frame: .zero, configuration: configuration)
            web.loadHTMLString("<p>x</p>", baseURL: url)
            while web.isLoading || web.url == nil {
                try await Task.sleep(for: .milliseconds(20))
            }
            return web
        }
        func post(_ web: WKWebView, _ value: String) async throws {
            _ = try await web.evaluateJavaScript(
                "window.webkit.messageHandlers.poseidonOpenThread.postMessage(\(value)); 1")
            try await Task.sleep(for: .milliseconds(200))
        }
        let good = try await page(at: origin)
        try await post(good, "'agent:main:dashboard:\(self.id)'")
        try await post(good, "'not a key'")
        try await post(good, "{}")
        let other = try await page(at: #require(URL(string: "https://other.example/")))
        try await post(other, "'agent:main:dashboard:other'")
        #expect(opened == ["agent:main:dashboard:\(self.id)"])
    }

    @Test func `the app's back button closes the page's panel`() async throws {
        let origin = try #require(URL(string: "https://gateway.example/plugin"))
        let detail = PoseidonWorkDetail()
        let configuration = WKWebViewConfiguration()
        PoseidonThreadHandler.attach(
            to: configuration.userContentController, url: origin, open: { _ in }, detail: detail)
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.loadHTMLString(
            """
            <script>const tell = (v) => webkit.messageHandlers.poseidonDetail.postMessage(v);
            addEventListener('poseidon-back', () => tell(false)); tell(true); tell('x')</script>
            """, baseURL: origin)
        func settle(_ open: Bool) async throws {
            for _ in 0..<100 where detail.isOpen != open {
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        try await settle(true)
        #expect(detail.isOpen)
        detail.back()
        try await settle(false)
        #expect(!detail.isOpen)
    }

    @Test func `other web views get no handler`() async throws {
        let configuration = WKWebViewConfiguration()
        try PoseidonThreadHandler.attach(
            to: configuration.userContentController, url: #require(URL(string: "https://gateway.example/")), open: nil)
        let web = WKWebView(frame: .zero, configuration: configuration)
        let missing = try await web.evaluateJavaScript("typeof window.webkit?.messageHandlers?.poseidonOpenThread")
        #expect(missing as? String == "undefined")
    }

    @Test func `the number is the page's count; a failed read keeps it; no connection shows none`() async {
        var reply: String? = #"{"ok":true,"result":{"ok":true,"counts":{"all":9,"can":4,"lam":1,"do":2,"ro":2}}}"#
        let api = InboxAPI { method, params in
            #expect(method == "plugins.sessionAction")
            #expect(params["pluginId"]?.value as? String == "lana-taskfollow")
            #expect(params["actionId"]?.value as? String == "map-count")
            guard let reply else { throw CancellationError() }
            return Data(reply.utf8)
        }
        let count = PoseidonWorkCount()
        await count.connect(api)
        #expect(count.value == 4)
        reply = nil
        await count.refresh()
        #expect(count.value == 4)
        for can in [6, 0, 2] {
            reply = #"{"ok":true,"result":{"ok":true,"counts":{"can":\#(can)}}}"#
            await count.refresh()
            #expect(count.value == can)
        }
        await count.connect(nil)
        #expect(count.value == 0)
    }
}
