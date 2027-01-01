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

/// Takes `poseidonOpenThread` messages from the top page of this Gateway only.
@MainActor
final class PoseidonThreadHandler: NSObject, WKScriptMessageHandler {
    static let name = "poseidonOpenThread"
    private let origin: GatewayTLSAuthority
    private let open: @MainActor (String) -> Void

    private init(origin: GatewayTLSAuthority, open: @escaping @MainActor (String) -> Void) {
        self.origin = origin
        self.open = open
    }

    /// Does nothing on the web views that were not given a way to open threads.
    static func attach(to controller: WKUserContentController, url: URL, open: (@MainActor (String) -> Void)?) {
        guard let open, let origin = GatewayTLSAuthority(url: url) else { return }
        controller.add(Self(origin: origin, open: open), contentWorld: .page, name: self.name)
    }

    func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let page = message.frameInfo.request.url,
              GatewayTLSAuthority(url: page) == self.origin,
              let link = PoseidonThreadLink(sessionKey: message.body as? String) else { return }
        self.open(link.sessionKey)
    }
}

extension EnvironmentValues {
    @Entry var poseidonOpenThread: (@MainActor (String) -> Void)?
}

struct PoseidonWorkScreen: View {
    @Environment(NodeAppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var failed: Int?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(verbatim: "Công việc").font(OpenClawType.title2)
                Spacer()
                Button { self.dismiss() } label: {
                    Image(systemName: "xmark").frame(width: 36, height: 36)
                        .background(OpenClawBrand.surfaceMuted, in: Circle())
                }
                .accessibilityLabel(Text(verbatim: "Đóng Công việc"))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            self.page
        }
        .background { OpenClawProBackground() }
        .accessibilityIdentifier("Poseidon.Work.Screen")
    }

    /// The same sign-in as upstream's `ControlUIHubScreen`.
    @ViewBuilder private var page: some View {
        let config = self.app.activeGatewayConnectConfig
        let token = AuthenticatedControlUI.storedOperatorToken(config: config)
        let native = IOSDashboardNativeGatewayAuthProvider(appModel: self.app, config: config)
        let authorization = config?.ingressAuthorization
        let url = PoseidonWork.url(config: config)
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
                .environment(\.poseidonOpenThread) { key in
                    self.app.openChat(sessionKey: key)
                    self.dismiss()
                }
                .ignoresSafeArea(.container, edges: .bottom)
        } else {
            VStack(spacing: 12) {
                Text(verbatim: "Chưa mở được trang Công việc. Kiểm tra kết nối với Gateway.")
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

struct PoseidonWorkButton: View {
    let open: () -> Void

    var body: some View {
        Button(action: self.open) {
            HStack(spacing: 10) {
                RootSidebarIcon(systemName: "point.3.connected.trianglepath.dotted")
                Text(verbatim: "Công việc").font(OpenClawType.subheadMedium)
                Spacer()
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.horizontal, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("Poseidon.Work")
    }
}
