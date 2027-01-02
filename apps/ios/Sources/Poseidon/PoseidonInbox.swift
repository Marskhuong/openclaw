import OpenClawKit
import SwiftUI

@MainActor
@Observable
final class PoseidonInbox {
    var presented = false {
        didSet { if !self.presented { self.viewer.stop() } }
    }

    /// The «Công việc» page, opened from the row under Inbox, and the number on its icon.
    var work = false
    let workCount = PoseidonWorkCount()

    /// The TickTick page, opened from the row under «Công việc», and the number on its icon.
    var ticktick = false
    let ticktickCount = PoseidonTickTickCount()

    var history = false {
        didSet { if self.history { self.viewer.stop() } }
    }

    var kind = InboxKind.all {
        didSet { self.keepViewer() }
    }

    var outcome = InboxOutcome.all
    var expanded: String? {
        didSet { self.keepViewer() }
    }

    let viewer = InboxViewer()
    private(set) var count: Int?
    private(set) var rows: [InboxEntry] = []
    private(set) var past: [InboxHistoryRow] = []
    private(set) var error: String?
    private(set) var loading = false
    private var revision = 0
    private var api: InboxAPI?
    private var gateway: String?

    /// The thread the PO last wrote in (PoseidonResume); nil when the Gateway has no answer.
    func lastThread() async -> PoseidonResume.Last? {
        for _ in 0..<50 where self.api == nil {
            guard await (try? Task.sleep(for: .milliseconds(200))) != nil else { return nil }
        }
        return try? await self.api?.sessionAction("last", [:])
    }

    func toggle(_ id: String) {
        self.expanded = self.expanded == id ? nil : id
    }

    /// The player belongs to the open row: it stops when that row is collapsed, left, filtered out or gone.
    private func keepViewer() {
        guard let id = self.viewer.id else { return }
        let shown = self.rows.contains { $0.id == id && self.kind.matches($0.item) }
        if self.expanded != id || !shown { self.viewer.stop() }
    }

    /// The phone loses its connection often (a locked screen, another network). On the same Gateway the list, the open
    /// row and what the PO was writing stay; only the way to the Gateway is new.
    func connect(_ api: InboxAPI?, gateway: String? = nil) async {
        self.revision += 1
        self.api = api
        if let gateway, gateway == self.gateway {
            if let api { self.rows.forEach { $0.reconnect(api) } }
            await self.refresh()
            return
        }
        self.gateway = gateway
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
            if !Task.isCancelled { await self.connect(nil, gateway: self.gateway) }
            return
        }
        let subscription = await session.makeServerEventSubscription(bufferingNewest: 1) {
            $0.event == "plugin.lana-inbox.changed"
        }
        defer { subscription.cancel() }
        guard !Task.isCancelled else { return }
        await self.connect(InboxAPI { method, params in
            try await session.request(method: method, params: params, ifCurrentRoute: route)
        }, gateway: gatewayID)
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
                let existing = Dictionary(self.rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                var seen = Set<String>()
                self.rows = page.items.filter { seen.insert($0.id).inserted }.map { item in
                    let entry = existing[item.id] ?? InboxEntry(item: item, api: api)
                    entry.update(item)
                    return entry
                }
                if !self.rows.contains(where: { $0.id == self.expanded }) { self.expanded = nil }
                self.keepViewer()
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
    @State private var resume = PoseidonResume()

    func body(content: Content) -> some View {
        let identity = "\(self.app.operatorAuthorityGeneration):\(self.app.isOperatorGatewayConnected)" +
            ":\(self.app.connectedGatewayID ?? "")"
        content
            .fullScreenCover(isPresented: self.$inbox.presented) {
                PoseidonInboxScreen(inbox: self.inbox)
            }
            .fullScreenCover(isPresented: self.$inbox.work) { PoseidonWorkScreen() }
            .fullScreenCover(isPresented: self.$inbox.ticktick) { PoseidonTickTickScreen() }
            .task(id: identity) { await self.inbox.observe(self.app) }
            .task(id: identity) { await self.inbox.workCount.observe(self.app) }
            .task(id: identity) { await self.inbox.ticktickCount.observe(self.app) }
            .task(id: "\(identity):\(self.phase == .active)") {
                guard self.phase == .active else { return }
                await self.resume.resume(self.app, inbox: self.inbox) { await self.inbox.lastThread() }
            }
            .onChange(of: self.phase) { _, phase in
                if phase == .background { self.resume.leave(self.app) }
                if phase == .active {
                    Task { await self.inbox.refresh() }
                    Task { await self.inbox.workCount.refresh() }
                    Task { await self.inbox.ticktickCount.refresh() }
                }
            }
    }
}

struct PoseidonInboxButton: View {
    let inbox: PoseidonInbox
    let visible: Bool
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            self.inboxRow
            PoseidonWorkButton(needed: self.inbox.workCount.value) {
                self.close()
                self.inbox.work = true
            }
            PoseidonTickTickButton(today: self.inbox.ticktickCount.value) {
                self.close()
                self.inbox.ticktick = true
            }
        }
    }

    private var inboxRow: some View {
        Button {
            self.close()
            self.inbox.history = false
            self.inbox.kind = .all
            self.inbox.outcome = .all
            self.inbox.presented = true
        } label: {
            HStack(spacing: 10) {
                RootSidebarIcon(systemName: "tray")
                    .poseidonCount(self.inbox.count ?? 0)
                Text(verbatim: "Inbox").font(OpenClawType.subheadMedium)
                Spacer()
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.horizontal, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("Poseidon.Inbox")
        .accessibilityValue(Text(verbatim: (self.inbox.count ?? 0) > 0 ? "\(self.inbox.count ?? 0) cần xử lý" : ""))
        .task(id: self.visible) {
            if self.visible {
                await self.inbox.refresh()
                await self.inbox.workCount.refresh()
                await self.inbox.ticktickCount.refresh()
            }
        }
    }
}
