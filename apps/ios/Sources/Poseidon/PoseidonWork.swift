import OpenClawKit
import SwiftUI
import WebKit

/// Poseidon: the «Công việc» page (Gateway plugin `lana-taskfollow`) inside the iPhone app.
///
/// The page is the one the Mac and the browser show. Only opening a thread differs: the page asks the
/// app, and the app closes the page and shows its own chat.
@MainActor
enum PoseidonWork {
    static func url(config: GatewayConnectConfig?) -> URL? {
        AuthenticatedControlUI.pageURL(config: config, path: "/plugin", queryItems: [
            URLQueryItem(name: "plugin", value: "lana-taskfollow"),
            URLQueryItem(name: "id", value: "follow"),
        ])
    }

    /// The thread a Control UI address of this Gateway names, for links kept in the Inbox.
    static func thread(in url: URL, gateway: URL?) -> PoseidonThreadLink? {
        guard let gateway, let origin = GatewayTLSAuthority(url: gateway), GatewayTLSAuthority(url: url) == origin
        else { return nil }
        let parts = url.path.split(separator: "/")
        guard parts.count >= 4, parts.suffix(4).prefix(3) == ["chat", "main", "dashboard"],
              let id = parts.last, UUID(uuidString: String(id)) != nil else { return nil }
        return PoseidonThreadLink(sessionKey: "agent:main:dashboard:\(id)")
    }
}

/// The page's panel of one work: while it is open, the app's own header holds the way back to the list.
@MainActor
@Observable
final class PoseidonWorkDetail {
    private(set) var isOpen = false
    @ObservationIgnored private weak var page: WKWebView?

    func show(_ open: Bool, in page: WKWebView?) {
        self.page = page
        self.isOpen = open
    }

    func back() {
        self.page?.evaluateJavaScript("window.dispatchEvent(new Event('poseidon-back'))")
    }
}

/// Takes `poseidonOpenThread` and `poseidonDetail` messages from the top page of this Gateway only.
@MainActor
final class PoseidonThreadHandler: NSObject, WKScriptMessageHandler {
    static let name = "poseidonOpenThread"
    static let detailName = "poseidonDetail"
    private let origin: GatewayTLSAuthority
    private let open: @MainActor (String) -> Void
    private let detail: PoseidonWorkDetail?

    private init(
        origin: GatewayTLSAuthority,
        open: @escaping @MainActor (String) -> Void,
        detail: PoseidonWorkDetail?)
    {
        self.origin = origin
        self.open = open
        self.detail = detail
    }

    /// Does nothing on the web views that were not given a way to open threads.
    static func attach(
        to controller: WKUserContentController,
        url: URL,
        open: (@MainActor (String) -> Void)?,
        detail: PoseidonWorkDetail? = nil)
    {
        guard let open, let origin = GatewayTLSAuthority(url: url) else { return }
        let handler = Self(origin: origin, open: open, detail: detail)
        controller.add(handler, contentWorld: .page, name: self.name)
        if detail != nil { controller.add(handler, contentWorld: .page, name: self.detailName) }
    }

    func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let page = message.frameInfo.request.url,
              GatewayTLSAuthority(url: page) == self.origin else { return }
        if message.name == Self.detailName {
            if let open = message.body as? Bool { self.detail?.show(open, in: message.webView) }
            return
        }
        guard let link = PoseidonThreadLink(sessionKey: message.body as? String) else { return }
        self.open(link.sessionKey)
    }
}

extension EnvironmentValues {
    @Entry var poseidonOpenThread: (@MainActor (String) -> Void)?
    @Entry var poseidonWorkDetail: PoseidonWorkDetail?
}

struct PoseidonWorkScreen: View {
    @Environment(NodeAppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var detail = PoseidonWorkDetail()

    var body: some View {
        VStack(spacing: 0) {
            PoseidonWorkHeader(detail: self.detail) { self.dismiss() }
            PoseidonPluginPage(name: "Công việc", detail: self.detail, address: PoseidonWork.url)
        }
        .background { OpenClawProBackground() }
        .accessibilityIdentifier("Poseidon.Work.Screen")
    }
}

/// A Gateway plugin's page, signed in like upstream's `ControlUIHubScreen`; its threads open in the app.
struct PoseidonPluginPage: View {
    @Environment(NodeAppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var failed: Int?
    let name: String
    var detail: PoseidonWorkDetail?
    let address: @MainActor (GatewayConnectConfig?) -> URL?

    var body: some View {
        let config = self.app.activeGatewayConnectConfig
        let token = AuthenticatedControlUI.storedOperatorToken(config: config)
        let native = IOSDashboardNativeGatewayAuthProvider(appModel: self.app, config: config)
        let authorization = config?.ingressAuthorization
        let url = self.address(config)
        let identity = AuthenticatedControlUI.webContentIdentity(
            config: config, storedOperatorToken: token, authorizationRevision: authorization?.revision)
        let cookie = AuthenticatedControlUI.dashboardAccessCookieAdmission(
            url: url,
            requiresCookie: authorization?.requiresForegroundSignIn == true,
            cookieForURL: { authorization?.dashboardCookie($0) })
        if let url, cookie.isAvailable, self.failed != identity {
            AuthenticatedControlUIWebView(
                url: url,
                authScript: authorization == nil
                    ? AuthenticatedControlUI.authUserScript(config: config, pageURL: url, storedOperatorToken: token)
                    : AuthenticatedControlUI.authUserScript(config: config, pageURL: url),
                tls: config?.tls,
                authScriptProvider: authorization == nil ? nil : {
                    await AuthenticatedControlUI.authUserScript(
                        config: config, pageURL: url, legacyCredentials: native?.legacyCredentials())
                },
                nativeGatewayAuthProvider: native,
                basicProxyCredentialProvider: { AuthenticatedControlUI.basicProxyCredential(config: config) },
                basicProxyDestination: authorization?.basicLogin?.destination,
                usesNativeEmbed: true,
                accessCookie: cookie.cookie,
                accessAdmissionIsCurrent: authorization?.isCurrent,
                accessResponseCheck: authorization?.checkResponse,
                onAccessCookieBoundaryFailure: { self.failed = identity })
                .id(identity)
                .environment(\.poseidonWorkDetail, self.detail)
                .environment(\.poseidonOpenThread) { key in
                    self.app.openChat(sessionKey: key)
                    self.dismiss()
                }
                .ignoresSafeArea(.container, edges: .bottom)
        } else {
            VStack(spacing: 12) {
                Text(verbatim: "Chưa mở được trang \(self.name). Kiểm tra kết nối với Gateway.")
                    .font(OpenClawType.subhead).multilineTextAlignment(.center)
                Button { self.failed = nil } label: {
                    Text(verbatim: "Thử lại").font(OpenClawType.subheadSemiBold)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// One line: the title, or the way back while a work's panel is open; the page's own close button at the right.
struct PoseidonWorkHeader: View {
    let detail: PoseidonWorkDetail
    let close: () -> Void

    var body: some View {
        HStack {
            if self.detail.isOpen {
                Button { self.detail.back() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left")
                        Text(verbatim: "Công việc")
                    }
                    .font(OpenClawType.headline)
                    .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                    .padding(.trailing, 16)
                    .contentShape(Rectangle())
                }
                .foregroundStyle(OpenClawBrand.accent)
                .accessibilityLabel(Text(verbatim: "Về danh sách Công việc"))
                .accessibilityIdentifier("Poseidon.Work.Back")
            } else {
                Text(verbatim: "Công việc").font(OpenClawType.title2)
            }
            Spacer()
            Button(action: self.close) {
                Image(systemName: "xmark").frame(width: 36, height: 36)
                    .background(OpenClawBrand.surfaceMuted, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Text(verbatim: "Đóng Công việc"))
        }
        .frame(minHeight: 44)
        .padding(.leading, 20)
        .padding(.trailing, 16)
        .padding(.vertical, 6)
    }
}

/// The checklist mark of «Công việc»: the strokes of Control UI's `listChecks`,
/// so the Mac and the iPhone show one icon.
struct PoseidonWorkIcon: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = min(rect.width, rect.height) / 24
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.midX + (x - 12) * unit, y: rect.midY + (y - 12) * unit)
        }
        var path = Path()
        for top: CGFloat in [7, 17] {
            path.move(to: point(3, top))
            path.addLine(to: point(5, top + 2))
            path.addLine(to: point(9, top - 2))
        }
        for y: CGFloat in [6, 12, 18] {
            path.move(to: point(13, y))
            path.addLine(to: point(21, y))
        }
        return path
    }
}

/// How many assignments need the PO: the count behind the page's «Cần anh» filter.
@MainActor
@Observable
final class PoseidonWorkCount {
    private(set) var value = 0
    private var api: InboxAPI?
    private var revision = 0

    private struct Reply: Decodable, Sendable {
        struct Counts: Decodable, Sendable { let can: Int }
        let counts: Counts
    }

    func connect(_ api: InboxAPI?) async {
        self.api = api
        self.value = 0
        await self.refresh()
    }

    /// Keeps the last number when a read fails; a slower, older answer never replaces a newer one.
    func refresh() async {
        guard let api else { return }
        self.revision += 1
        let version = self.revision
        guard let reply: Reply = try? await api.pluginAction("lana-taskfollow", "map-count", [:]),
              version == self.revision else { return }
        self.value = reply.counts.can
    }

    /// The plugin announces every change; the page's own state also moves with time,
    /// so the number is read each minute too.
    func observe(_ app: NodeAppModel) async {
        let session = app.operatorSession
        guard app.isOperatorGatewayConnected, let gatewayID = app.connectedGatewayID,
              let route = await session.currentRoute(ifGatewayID: gatewayID)
        else {
            if !Task.isCancelled { await self.connect(nil) }
            return
        }
        let subscription = await session.makeServerEventSubscription(bufferingNewest: 1) {
            $0.event == "plugin.lana-taskfollow.changed"
        }
        defer { subscription.cancel() }
        guard !Task.isCancelled else { return }
        await self.connect(InboxAPI { method, params in
            try await session.request(method: method, params: params, ifCurrentRoute: route)
        })
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(60))
                    if !Task.isCancelled { await self.refresh() }
                }
            }
            for await _ in subscription.events {
                // Changes come in bursts; only the newest waits while this sleeps.
                try? await Task.sleep(for: .seconds(2))
                await self.refresh()
            }
            group.cancelAll()
        }
    }
}

struct PoseidonWorkButton: View {
    /// Assignments that need the PO.
    let needed: Int
    let open: () -> Void

    var body: some View {
        Button(action: self.open) {
            HStack(spacing: 10) {
                PoseidonWorkIcon()
                    .stroke(style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                    .frame(width: 22, height: 22)
                    .poseidonCount(self.needed)
                    .accessibilityHidden(true)
                Text(verbatim: "Công việc").font(OpenClawType.subheadMedium)
                Spacer()
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.horizontal, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("Poseidon.Work")
        .accessibilityValue(Text(verbatim: self.needed > 0 ? "\(self.needed) cần anh" : ""))
    }
}

/// The red number on a sidebar icon, one look for every row; nothing at zero.
/// Its size is fixed, as the icons' is, and every digit is equally wide: more digits only make it longer.
struct PoseidonCountBadge: View {
    let number: Int

    private static let font = Font(UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold))

    var body: some View {
        if self.number > 0 {
            Text(verbatim: self.number > 999 ? "999+" : "\(self.number)")
                .font(Self.font)
                .foregroundStyle(.white)
                .padding(.horizontal, 4)
                .frame(minWidth: 16)
                .frame(height: 16)
                .background(Color(red: 0.9, green: 0.28, blue: 0.3), in: Capsule())
                .fixedSize()
        }
    }
}

extension View {
    /// Puts the number on a 22 pt sidebar icon, at the same place on every row.
    func poseidonCount(_ number: Int) -> some View {
        self.overlay(alignment: .topTrailing) { PoseidonCountBadge(number: number).offset(x: 11, y: -9) }
    }
}
