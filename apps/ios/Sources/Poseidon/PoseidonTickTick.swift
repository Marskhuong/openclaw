import OpenClawKit
import OpenClawProtocol
import SwiftUI

/// Poseidon: the «TickTick» page (Gateway plugin `lana-inbox`) inside the iPhone app. The page is the one the Mac
/// shows.
@MainActor
enum PoseidonTickTick {
    static func url(config: GatewayConnectConfig?) -> URL? {
        AuthenticatedControlUI.pageURL(config: config, path: "/plugin", queryItems: [
            URLQueryItem(name: "plugin", value: "lana-inbox"),
            URLQueryItem(name: "id", value: "ticktick"),
        ])
    }
}

struct PoseidonTickTickScreen: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(verbatim: "TickTick").font(OpenClawType.title2)
                Spacer()
                Button { self.dismiss() } label: {
                    Image(systemName: "xmark").frame(width: 36, height: 36)
                        .background(OpenClawBrand.surfaceMuted, in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text(verbatim: "Đóng TickTick"))
            }
            .padding(.leading, 20)
            .padding(.trailing, 16)
            .padding(.vertical, 6)
            PoseidonPluginPage(name: "TickTick", address: PoseidonTickTick.url)
        }
        .background { OpenClawProBackground() }
        .accessibilityIdentifier("Poseidon.TickTick.Screen")
    }
}

/// How many open tasks are due today in Vietnam. The Gateway keeps the last list and counts; when that list is old, the
/// app reads TickTick through the Gateway with the PO's own sign-in, as the page does, and hands the answer over.
@MainActor
@Observable
final class PoseidonTickTickCount {
    private(set) var value = 0
    private var api: InboxAPI?
    private var revision = 0

    struct Reply: Decodable, Sendable {
        struct Call: Decodable, Sendable {
            let kind, name: String
            let args: AnyCodable
        }

        let count: Int
        let at: Double?
        let now: Double
        let sessionKey: String
        let calls: [Call]
    }

    func connect(_ api: InboxAPI?) async {
        self.api = api
        self.value = 0
        await self.refresh()
    }

    /// Keeps the last number when a read fails; a slower, older answer never replaces a newer one.
    /// `maxAge` is how old, in seconds, the Gateway's list may be before TickTick is read again.
    func refresh(maxAge: Double = 60) async {
        guard let api else { return }
        self.revision += 1
        let version = self.revision
        guard let kept: Reply = try? await api.pluginAction("lana-inbox", "ticktick.count", [:]),
              version == self.revision else { return }
        if kept.at != nil { self.value = kept.count }
        if let at = kept.at, kept.now - at < maxAge * 1000 { return }
        var payload: InboxAPI.Params = ["startedAt": .init(kept.now)]
        for call in kept.calls {
            guard let data = try? await api.request("tools.invoke", [
                "name": .init(call.name), "args": call.args, "sessionKey": .init(kept.sessionKey),
                "agentId": .init("main"), "idempotencyKey": .init("tt-count-\(UUID().uuidString)"),
            ]), let parts = Self.parts(of: data) else { return }
            payload[call.kind] = .init(["ok": AnyCodable(true), "json": AnyCodable(parts)])
        }
        guard let fresh: Synced = try? await api.pluginAction("lana-inbox", "ticktick.sync", payload),
              version == self.revision else { return }
        self.value = fresh.count ?? self.value
    }

    /// The list of a `tools.invoke` answer as JSON text in parts: the Gateway limits the size of one string.
    static func parts(of data: Data) -> [String]? {
        guard let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any], reply["ok"] as? Bool == true,
              let output = reply["output"] as? [String: Any],
              let details = output["details"] as? [String: Any],
              let content = details["structuredContent"] as? [String: Any], let list = content["result"] as? [Any],
              let json = try? JSONSerialization.data(withJSONObject: list),
              let text = String(bytes: json, encoding: .utf8) else { return nil }
        var rest = Substring(text)
        var parts: [String] = []
        while !rest.isEmpty {
            parts.append(String(rest.prefix(30000)))
            rest = rest.dropFirst(30000)
        }
        return parts
    }

    private struct Synced: Decodable, Sendable { let count: Int? }

    /// The Gateway announces every change it sees. The day also turns at midnight, so the kept list is counted again
    /// each
    /// minute, and TickTick itself is read again after ten.
    func observe(_ app: NodeAppModel) async {
        let session = app.operatorSession
        guard app.isOperatorGatewayConnected, let gatewayID = app.connectedGatewayID,
              let route = await session.currentRoute(ifGatewayID: gatewayID)
        else {
            if !Task.isCancelled { await self.connect(nil) }
            return
        }
        let subscription = await session.makeServerEventSubscription(bufferingNewest: 1) {
            $0.event == "plugin.lana-inbox.ticktick"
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
                    if !Task.isCancelled { await self.refresh(maxAge: 600) }
                }
            }
            for await _ in subscription.events {
                await self.refresh(maxAge: 600)
            }
            group.cancelAll()
        }
    }
}

struct PoseidonTickTickButton: View {
    /// Open tasks due today.
    let today: Int
    let open: () -> Void

    var body: some View {
        Button(action: self.open) {
            HStack(spacing: 10) {
                RootSidebarIcon(systemName: "checkmark.circle")
                    .overlay(alignment: .topTrailing) { PoseidonCountBadge(number: self.today) }
                Text(verbatim: "TickTick").font(OpenClawType.subheadMedium)
                Spacer()
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.horizontal, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("Poseidon.TickTick")
        .accessibilityValue(Text(verbatim: self.today > 0 ? "\(self.today) việc hạn hôm nay" : ""))
    }
}
