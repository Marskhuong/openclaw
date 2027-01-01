import SwiftUI
import Testing
import WebKit
import XCTest
@testable import OpenClaw

@MainActor
struct PoseidonInboxViewerTests {
    let fixture = InboxFixture()
    let inbox = PoseidonInbox()

    private func wait(_ done: () -> Bool) async throws {
        for _ in 0..<100 where !done() {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(done())
    }

    private func playing() async throws -> InboxEntry {
        self.fixture.viewer = InboxFixture.viewer(InboxFixture.youtube)
        self.inbox.presented = true
        await self.inbox.connect(self.fixture.api)
        let row = try #require(self.inbox.rows.first)
        self.inbox.toggle(row.id)
        #expect(self.inbox.viewer.id == nil && !self.fixture.actions.contains("screen.viewer")) // opening asks nothing
        self.inbox.viewer.start(row)
        try await self.wait { self.inbox.viewer.phase == .player }
        return row
    }

    @Test func `a link that cannot be embedded gives the card with the reason`() async throws {
        await self.inbox.connect(self.fixture.api)
        let row = try #require(self.inbox.rows.first)
        self.inbox.toggle(row.id)
        self.inbox.viewer.start(row)
        try await self.wait { self.inbox.viewer.phase != .loading }
        #expect(self.inbox.viewer.phase == .card("Nội dung này riêng tư hoặc không cho nhúng, cần mở bằng link."))
        #expect(self.inbox.viewer.page == nil)
    }

    @Test(arguments: ["collapse", "other", "history", "filter", "close", "disconnect", "gone"])
    func `the player stops when its row is left`(_ how: String) async throws {
        let row = try await self.playing()
        let old = try #require(self.inbox.viewer.page)
        switch how {
        case "collapse": self.inbox.toggle(row.id)
        case "other": self.inbox.toggle("2")
        case "history": self.inbox.history = true
        case "filter": self.inbox.kind = .photo
        case "close": self.inbox.presented = false
        case "disconnect": await self.inbox.connect(nil)
        default:
            self.fixture.workPage = #"{"ok":true,"result":{"now":1,"counts":{"work":0,"history":5},"items":[]}}"#
            await self.inbox.refresh()
        }
        #expect(self.inbox.viewer.id == nil && self.inbox.viewer.page == nil)
        #expect(old.web.navigationDelegate == nil && old.web.superview == nil)
    }

    @Test func `discussion and refresh keep the player, closing it keeps the discussion`() async throws {
        let row = try await self.playing()
        let page = try #require(self.inbox.viewer.page)
        row.toggle(.discuss)
        await row.observe(in: self.inbox)
        row.draft = "Mai"
        await self.inbox.refresh()
        #expect(self.inbox.viewer.page === page)
        self.inbox.viewer.stop()
        #expect(row.panel == .discuss && row.draft == "Mai" && row.messages.count == 2)
    }

    @Test(arguments: [
        ("youtube", "https://www.youtube-nocookie.com/embed/aqz-KE-bpKQ?rel=0", true),
        ("tiktok", "https://www.tiktok.com/player/v1/6718335390845095173?rel=0", true),
        ("facebook", "https://www.facebook.com/plugins/post.php?href=x", true),
        ("youtube", "https://evil.example/embed/aqz-KE-bpKQ", false),
        ("youtube", "http://www.youtube-nocookie.com/embed/aqz-KE-bpKQ", false),
        ("tiktok", "https://www.tiktok.com/@a", false),
        ("facebook", "https://www.facebook.com/login", false),
        ("facebook", "https://x@www.facebook.com/plugins/post.php", false),
        ("other", "https://www.tiktok.com/player/v1/1", false),
    ])
    func `only the three players are framed`(_ provider: String, _ src: String, _ allowed: Bool) {
        let player = InboxPlayer(.init(provider: provider, kind: "video", src: src, portrait: false))
        #expect((player != nil) == allowed)
        if let player {
            let html = InboxPlayerPage.html(player)
            #expect(html.contains("frame-src \(player.origin)\"") && html.contains("default-src 'none'"))
            #expect(html.contains("sandbox=\"allow-scripts") && !html.contains("allow-top-navigation"))
        }
    }
}

/// Real players over the network, only when asked: TEST_RUNNER_POSEIDON_LIVE={"name": <embed>, …}.
@MainActor
final class PoseidonInboxViewerLiveTests: XCTestCase {
    func testLivePlayers() async throws {
        let text = ProcessInfo.processInfo.environment["POSEIDON_LIVE"] ?? ""
        try XCTSkipIf(text.isEmpty, "live only")
        let cases = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        InboxPlayerPage.needsTap = []
        defer { InboxPlayerPage.needsTap = .all }
        for (name, embed) in cases.sorted(by: { $0.key < $1.key }) {
            let json = try JSONSerialization.data(withJSONObject: embed)
            try await self.live(name, embed: String(bytes: json, encoding: .utf8) ?? "")
        }
    }

    private func live(_ name: String, embed: String) async throws {
        let fixture = InboxFixture()
        fixture.viewer = InboxFixture.viewer(embed)
        let inbox = PoseidonInbox()
        inbox.presented = true
        await inbox.connect(fixture.api)
        let row = try XCTUnwrap(inbox.rows.first)
        inbox.toggle(row.id)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(
            rootView: PoseidonInboxScreen(inbox: inbox).environment(\.scenePhase, .active))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        inbox.viewer.start(row)
        try await Task.sleep(for: .seconds(8))
        var clock = "none"
        if let page = inbox.viewer.page {
            _ = try? await page.web.evaluateJavaScript(Self.play)
            for _ in 0..<20 where (Double(clock) ?? 0) < 1 {
                try await Task.sleep(for: .seconds(1))
                clock = try await (page.web.evaluateJavaScript("String(window.T)") as? String) ?? "none"
            }
        }
        let settled = inbox.viewer.page?.settled ?? false
        print("LIVE \(name) phase=\(inbox.viewer.phase) settled=\(settled) clock=\(clock)")
        if inbox.viewer.phase == .player { XCTAssertTrue(settled, name) }
        let png = UIGraphicsImageRenderer(bounds: window.bounds).pngData { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let shot = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        shot.name = "live-\(name)"
        shot.lifetime = .keepAlways
        self.add(shot)
        let web = inbox.viewer.page?.web
        inbox.toggle(row.id)
        XCTAssertNil(inbox.viewer.page)
        if let web {
            try await Task.sleep(for: .seconds(1))
            let frames = try await web.evaluateJavaScript("document.querySelectorAll('iframe').length") as? Int
            XCTAssertEqual(frames, 0)
        }
    }

    private static let play = #"""
    window.T = 0;
    addEventListener("message", (e) => {
      let m = e.data; if (typeof m === "string") { try { m = JSON.parse(m) } catch { return } }
      const t = m?.info?.currentTime ?? m?.value?.currentTime; if (t) window.T = t;
    });
    (() => { const w = document.querySelector("iframe").contentWindow;
      for (const f of ["mute", "playVideo"]) w.postMessage(JSON.stringify({ event: "command", func: f, args: [] }), "*");
      for (const t of ["mute", "play"]) w.postMessage({ type: t, "x-tiktok-player": true }, "*"); })(); 1
    """#
}
