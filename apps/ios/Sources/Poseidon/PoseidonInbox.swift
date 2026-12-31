import OpenClawKit
import SwiftUI

@MainActor
@Observable
final class PoseidonInbox {
    var presented = false
    var history = false
    var kind = InboxKind.all
    var outcome = InboxOutcome.all
    var expanded: String?
    private(set) var count: Int?
    private(set) var rows: [InboxEntry] = []
    private(set) var past: [InboxHistoryRow] = []
    private(set) var error: String?
    private(set) var loading = false
    private var revision = 0
    private var api: InboxAPI?

    func toggle(_ id: String) {
        self.expanded = self.expanded == id ? nil : id
    }

    func connect(_ api: InboxAPI?) async {
        self.revision += 1
        self.api = api
        self.count = nil
        self.rows = []
        self.past = []
        self.loading = false
        self.expanded = nil
        await self.refresh()
    }

    func observe(_ app: NodeAppModel) async {
        let session = app.operatorSession
        guard app.isOperatorGatewayConnected, let gatewayID = app.connectedGatewayID,
              let route = await session.currentRoute(ifGatewayID: gatewayID)
        else {
            if !Task.isCancelled { await self.connect(nil) }
            return
        }
        let subscription = await session.makeServerEventSubscription(bufferingNewest: 1) {
            $0.event == "plugin.lana-inbox.changed"
        }
        defer { subscription.cancel() }
        guard !Task.isCancelled else { return }
        await self.connect(InboxAPI { method, params in
            try await session.request(method: method, params: params, ifCurrentRoute: route)
        })
        for await _ in subscription.events {
            await self.refresh()
        }
    }

    func refresh() async {
        guard let api else {
            self.error = "Chưa kết nối với Gateway."
            return
        }
        self.revision += 1
        let version = self.revision
        self.loading = true
        defer { if version == self.revision { self.loading = false } }
        do {
            if self.history {
                let page: InboxPage<InboxHistoryRow> = try await api.sessionAction("list", ["tab": .init("history")])
                guard version == self.revision else { return }
                self.count = page.counts.work
                self.past = page.items
            } else {
                let page: InboxPage<InboxItem> = try await api.sessionAction("list", ["tab": .init("work")])
                guard version == self.revision else { return }
                self.count = page.counts.work
                let existing = Dictionary(uniqueKeysWithValues: self.rows.map { ($0.id, $0) })
                self.rows = page.items.map { item in
                    let entry = existing[item.id] ?? InboxEntry(item: item, api: api)
                    entry.update(item)
                    return entry
                }
                if !self.rows.contains(where: { $0.id == self.expanded }) { self.expanded = nil }
            }
            self.error = nil
        } catch {
            if version == self.revision, !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}

struct PoseidonInboxHost: ViewModifier {
    @Environment(NodeAppModel.self) private var app
    @Environment(\.scenePhase) private var phase
    @Bindable var inbox: PoseidonInbox

    func body(content: Content) -> some View {
        let identity = "\(self.app.operatorAuthorityGeneration):\(self.app.isOperatorGatewayConnected)" +
            ":\(self.app.connectedGatewayID ?? "")"
        content
            .fullScreenCover(isPresented: self.$inbox.presented) {
                PoseidonInboxScreen(inbox: self.inbox)
            }
            .task(id: identity) { await self.inbox.observe(self.app) }
            .onChange(of: self.phase) { _, phase in
                if phase == .active { Task { await self.inbox.refresh() } }
            }
    }
}

struct PoseidonInboxButton: View {
    let inbox: PoseidonInbox
    let visible: Bool
    let close: () -> Void

    var body: some View {
        Button {
            self.close()
            self.inbox.history = false
            self.inbox.kind = .all
            self.inbox.outcome = .all
            self.inbox.presented = true
        } label: {
            HStack(spacing: 10) {
                RootSidebarIcon(systemName: "tray")
                Text(verbatim: "Inbox").font(OpenClawType.subheadMedium)
                Spacer()
                if let count = self.inbox.count {
                    Text(verbatim: "\(count)")
                        .font(OpenClawType.captionBold)
                        .foregroundStyle(OpenClawBrand.prominentForeground)
                        .padding(.horizontal, 7)
                        .frame(minWidth: 22, minHeight: 22)
                        .background(OpenClawBrand.prominentFill, in: Capsule())
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.horizontal, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("Poseidon.Inbox")
        .task(id: self.visible) {
            if self.visible { await self.inbox.refresh() }
        }
    }
}
