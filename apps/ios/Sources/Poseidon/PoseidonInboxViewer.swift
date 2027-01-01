import SwiftUI
import WebKit

/// «Xem tại đây» (PO brief 0101-1615): the one player of the Inbox, shown under its row.
/// The Gateway plugin works out the address (`screen.viewer`); only the three platforms' own players are framed here,
/// in a separate web view that keeps nothing and has no way to the app, its session or its bridges.
@MainActor
@Observable
final class InboxViewer {
    struct Answer: Decodable {
        struct Embed: Decodable, Equatable {
            let provider, kind, src: String
            let portrait: Bool
        }

        let embed: Embed?
        let reason: String?
    }

    enum Phase: Equatable {
        case loading
        case player
        case card(String)
    }

    private(set) var id: String?
    private(set) var phase = Phase.loading
    private(set) var embed: Answer.Embed?
    private(set) var page: InboxPlayerPage?
    private var work: Task<Void, Never>?

    func start(_ row: InboxEntry) {
        self.stop()
        self.id = row.id
        self.phase = .loading
        self.work = Task { [weak self] in
            do {
                let answer: Answer = try await row.api.sessionAction("viewer", ["id": .init(row.id)])
                guard !Task.isCancelled, let self, self.id == row.id else { return }
                guard let embed = answer.embed else {
                    self.fail(answer.reason ?? "Chưa xem được ở đây.")
                    return
                }
                guard let player = InboxPlayer(embed) else {
                    self.fail("Trang này chưa xem được trong Inbox.")
                    return
                }
                self.embed = embed
                self.page = InboxPlayerPage(player) { [weak self] signal in self?.receive(signal, from: player) }
                self.phase = .player
                try await Task.sleep(for: .seconds(20))
                if self.page?.settled == false { self.fail("\(player.name) tải quá lâu.") }
            } catch {
                if !Task.isCancelled { self?.fail(error.localizedDescription) }
            }
        }
    }

    func stop() {
        self.work?.cancel()
        self.work = nil
        self.page?.close()
        self.page = nil
        self.embed = nil
        self.id = nil
    }

    private func fail(_ reason: String) {
        self.page?.close()
        self.page = nil
        self.embed = nil
        self.phase = .card(reason)
    }

    private func receive(_ signal: InboxPlayerPage.Signal, from player: InboxPlayer) {
        guard self.page?.player == player else { return }
        switch signal {
        case .ready: self.page?.settled = true
        case .failed: self.fail("\(player.name) không phát được nội dung này ở đây.")
        case .busy: self.fail("\(player.name) đang giới hạn lượt xem, thử lại sau vài phút.")
        }
    }
}

/// A player address of YouTube, TikTok or Facebook; nil for anything else.
struct InboxPlayer: Equatable {
    let provider, name: String
    let url: URL
    let origin: String

    init?(_ embed: InboxViewer.Answer.Embed) {
        let rule: (name: String, host: String, path: String)
        switch embed.provider {
        case "youtube": rule = ("YouTube", "www.youtube-nocookie.com", #"^/embed/[\w-]{11}$"#)
        case "tiktok": rule = ("TikTok", "www.tiktok.com", #"^/player/v1/[0-9]+$"#)
        case "facebook": rule = ("Facebook", "www.facebook.com", #"^/plugins/(video|post)\.php$"#)
        default: return nil
        }
        guard let url = URL(string: embed.src), url.scheme == "https", url.host() == rule.host,
              url.port == nil, url.user() == nil,
              url.path().range(of: rule.path, options: .regularExpression) != nil else { return nil }
        self.provider = embed.provider
        self.name = rule.name
        self.url = url
        self.origin = "https://\(rule.host)"
    }
}

/// The web view of one player: a local page with a single sandboxed frame.
@MainActor
final class InboxPlayerPage: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    enum Signal: String { case ready, failed, busy }

    /// YouTube asks an app to name itself by its bundle ID as the referring address; without one it does not play.
    static let base = URL(string: "https://\((Bundle.main.bundleIdentifier ?? "app.invalid").lowercased())/")
    /// The listener lives in a world of its own: the page and the framed player cannot reach the message handler.
    private static let world = WKContentWorld.world(name: "PoseidonInboxViewer")

    let player: InboxPlayer
    let web: WKWebView
    var settled = false
    private let report: (Signal) -> Void
    /// Nothing plays without a tap in the player. Changed only by the live test, which cannot tap.
    static var needsTap: WKAudiovisualMediaTypes = .all

    init(_ player: InboxPlayer, report: @escaping (Signal) -> Void) {
        self.player = player
        self.report = report
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = Self.needsTap
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.preferences.isElementFullscreenEnabled = true
        self.web = WKWebView(frame: .zero, configuration: config)
        super.init()
        config.userContentController.add(InboxWeakHandler(self), contentWorld: Self.world, name: "viewer")
        config.userContentController.addUserScript(WKUserScript(
            source: Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: Self.world))
        self.web.navigationDelegate = self
        self.web.uiDelegate = self
        self.web.isOpaque = false
        self.web.backgroundColor = .clear
        self.web.scrollView.isScrollEnabled = false
        self.web.scrollView.contentInsetAdjustmentBehavior = .never
        self.web.loadHTMLString(Self.html(player), baseURL: Self.base)
    }

    func close() {
        self.web.navigationDelegate = nil
        self.web.uiDelegate = nil
        self.web.stopLoading()
        self.web.configuration.userContentController.removeAllScriptMessageHandlers()
        self.web.loadHTMLString("", baseURL: nil) // the player ends with its document
        self.web.removeFromSuperview()
    }

    static func html(_ player: InboxPlayer) -> String {
        var address = player.url
        if player.provider == "youtube", let base = self.base {
            address.append(queryItems: [URLQueryItem(name: "origin", value: String(base.absoluteString.dropLast()))])
        }
        let source = address.absoluteString.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
        let policy = "default-src 'none'; style-src 'unsafe-inline'; frame-src \(player.origin)"
        let sandbox = "allow-scripts allow-same-origin allow-popups allow-popups-to-escape-sandbox allow-presentation"
        return """
        <!doctype html><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="\(policy)">
        <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1">
        <style>html,body{margin:0;height:100%;background:transparent}
        iframe{display:block;border:0;width:100%;height:100%}</style>
        <iframe src="\(source)" sandbox="\(sandbox)" allow="encrypted-media; fullscreen; picture-in-picture" \
        allowfullscreen referrerpolicy="strict-origin-when-cross-origin"></iframe>
        """
    }

    /// Same reading of the players' messages as the Mac page (`playerSignal` in lana-inbox).
    private static let script = #"""
    const tell = (s) => webkit.messageHandlers.viewer.postMessage(s);
    addEventListener("message", (e) => {
      const frame = document.querySelector("iframe");
      if (!frame || e.source !== frame.contentWindow || e.origin !== new URL(frame.src).origin) return;
      let m = e.data;
      if (m === "[tea-sdk]ready") { tell("ready"); return; } // TikTok says onPlayerReady only once it plays
      if (typeof m === "string") { try { m = JSON.parse(m); } catch { return; } }
      if (m?.["x-tiktok-player"]) {
        const code = Number(m.value?.errorCode);
        if (m.type === "onPlayerReady") tell("ready");
        else if (m.type === "onPlayerError" && code !== 3002) tell(code === 2005 ? "busy" : "failed");
      } else if (e.origin === "https://www.youtube-nocookie.com") {
        if (m?.event === "onError") tell("failed");
        else if (m?.event === "onReady" || m?.event === "initialDelivery") tell("ready");
      }
    });
    // A frame that failed to load also fires "load", so YouTube and TikTok count only once their player speaks.
    // Facebook's says nothing to other pages; the server has just checked it. (A frame's load never reaches window.)
    document.addEventListener("load", (e) => {
      if (e.target?.src?.startsWith("https://www.facebook.com/")) tell("ready");
    }, true);
    const hello = setInterval(() => {
      const frame = document.querySelector("iframe");
      if (!frame?.src.startsWith("https://www.youtube-nocookie.com/")) return;
      frame.contentWindow.postMessage(
        JSON.stringify({ event: "listening", id: 1, channel: "widget" }), "https://www.youtube-nocookie.com");
    }, 500);
    setTimeout(() => clearInterval(hello), 20000);
    """#

    func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let text = message.body as? String,
              let signal = Signal(rawValue: text) else { return }
        self.report(signal)
    }

    func webView(_: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let frame = action.targetFrame else { return .allow } // a new window: createWebViewWith decides
        if frame.isMainFrame {
            return action.navigationType == .other && action.request.url == Self.base ? .allow : .cancel
        }
        return ["https", "about", "blob"].contains(action.request.url?.scheme ?? "") ? .allow : .cancel
    }

    /// A tap on «Xem trên YouTube» and the like: outside, as «Mở link» does. Scripts cannot open windows by themselves.
    func webView(
        _: WKWebView,
        createWebViewWith _: WKWebViewConfiguration,
        for action: WKNavigationAction,
        windowFeatures _: WKWindowFeatures) -> WKWebView?
    {
        if let url = action.request.url, url.scheme == "https" { UIApplication.shared.open(url) }
        return nil
    }

    func webViewWebContentProcessDidTerminate(_: WKWebView) {
        self.report(.failed)
    }
}

/// `WKUserContentController` keeps its handlers alive; this one does not keep the page.
private final class InboxWeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: InboxPlayerPage?
    init(_ target: InboxPlayerPage) {
        self.target = target
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        self.target?.userContentController(controller, didReceive: message)
    }
}

/// The player is owned by `InboxViewer`, so a list redraw or a scroll away and back never reloads it.
private struct InboxPlayerView: UIViewRepresentable {
    let page: InboxPlayerPage

    func makeUIView(context _: Context) -> UIView {
        UIView()
    }

    func updateUIView(_ holder: UIView, context _: Context) {
        guard self.page.web.superview !== holder else { return }
        holder.subviews.forEach { $0.removeFromSuperview() }
        self.page.web.frame = holder.bounds
        self.page.web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        holder.addSubview(self.page.web)
    }
}

struct PoseidonInboxViewerPanel: View {
    let viewer: InboxViewer
    let item: InboxItem
    let open: () -> Void
    @State private var width: CGFloat = 0

    private var height: CGFloat {
        guard let embed = self.viewer.embed else { return 200 }
        if embed.kind == "post" { return 520 }
        return embed.portrait ? min(520, max(200, self.width * 16 / 9)) : max(200, self.width * 9 / 16)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(verbatim: "Xem tại đây").font(OpenClawType.subheadSemiBold)
                Spacer()
                Button { self.viewer.stop() } label: {
                    Text(verbatim: "Đóng ✕").font(OpenClawType.footnoteMedium)
                        .foregroundStyle(OpenClawBrand.textSecondary)
                        .frame(minHeight: 36).contentShape(Rectangle())
                }
            }
            switch self.viewer.phase {
            case .loading:
                ProgressView { Text(verbatim: "Đang tải…").font(OpenClawType.caption) }
                    .controlSize(.small).frame(maxWidth: .infinity, minHeight: 120)
            case .player:
                if let page = self.viewer.page {
                    InboxPlayerView(page: page)
                        .frame(maxWidth: .infinity).frame(height: self.height)
                        .background(OpenClawBrand.surfaceMuted)
                        .clipShape(.rect(cornerRadius: 10))
                        .accessibilityIdentifier("Poseidon.Inbox.Player")
                }
            case let .card(reason):
                VStack(alignment: .leading, spacing: 8) {
                    Label { Text(verbatim: self.item.title).font(OpenClawType.subheadSemiBold) }
                        icon: { Image(systemName: self.item.symbol) }
                    if !self.item.summary.isEmpty, self.item.summary != self.item.title {
                        Text(verbatim: self.item.summary).font(OpenClawType.footnote).lineLimit(3)
                    }
                    Text(verbatim: reason).font(OpenClawType.footnote).foregroundStyle(OpenClawBrand.textSecondary)
                    InboxChip(title: "Mở link ↗", selected: true, tap: self.open)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { self.width = $0 }
        .padding(12)
        .overlay { RoundedRectangle(cornerRadius: 14).stroke(OpenClawBrand.border) }
    }
}
