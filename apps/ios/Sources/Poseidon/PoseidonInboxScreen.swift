import SwiftUI

struct PoseidonInboxScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Bindable var inbox: PoseidonInbox

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(verbatim: "Inbox").font(OpenClawType.title2)
                Spacer()
                Button { self.dismiss() } label: {
                    Image(systemName: "xmark").frame(width: 36, height: 36)
                        .background(OpenClawBrand.surfaceMuted, in: Circle())
                }
                .accessibilityLabel(Text(verbatim: "Đóng Inbox"))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            HStack(spacing: 24) {
                self.tab("Cần xử lý", history: false)
                self.tab("Lịch sử", history: true)
                if self.inbox.loading, self.inbox.count == nil { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 20)
            Divider()
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    if self.inbox.history {
                        ForEach(InboxOutcome.allCases, id: \.self) { filter in
                            InboxChip(title: filter.title, selected: self.inbox.outcome == filter, inset: 7) {
                                self.inbox.outcome = filter
                            }
                        }
                    } else {
                        ForEach(InboxKind.allCases, id: \.self) { filter in
                            InboxChip(title: filter.title, selected: self.inbox.kind == filter) {
                                self.inbox.kind = filter
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
            }
            .scrollIndicators(.hidden)
            .padding(.vertical, 12)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let error = self.inbox.error {
                        Text(verbatim: error).font(OpenClawType.subhead).foregroundStyle(OpenClawBrand.danger)
                        Button { Task { await self.inbox.refresh() } } label: {
                            Text(verbatim: "Thử lại").font(OpenClawType.subheadSemiBold).padding(.vertical, 12)
                        }
                    }
                    if self.inbox.history {
                        let rows = self.inbox.past.filter(self.inbox.outcome.matches)
                        if rows.isEmpty { self.empty }
                        ForEach(rows) { row in
                            Divider()
                            VStack(alignment: .leading, spacing: 5) {
                                Text(verbatim: row.title).font(OpenClawType.headline)
                                Text(verbatim: row.outcomeText).font(OpenClawType.footnote)
                                    .foregroundStyle(OpenClawBrand.textSecondary)
                            }
                            .padding(.vertical, 16)
                        }
                    } else {
                        let rows = self.inbox.rows.filter { self.inbox.kind.matches($0.item) }
                        if rows.isEmpty { self.empty }
                        ForEach(rows) { row in
                            Divider()
                            PoseidonInboxRow(inbox: self.inbox, row: row)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 28)
            }
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await self.inbox.refresh() }
            .task(id: self.inbox.history) { await self.inbox.refresh() }
            .task(id: self.phase) {
                guard self.phase == .active else { return }
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(30)) } catch { return }
                    await self.inbox.refresh()
                }
            }
        }
        .buttonStyle(.plain)
        .background(OpenClawBrand.canvas)
        .foregroundStyle(OpenClawBrand.textStrong)
    }

    @ViewBuilder private var empty: some View {
        if !self.inbox.loading, self.inbox.error == nil {
            Text(verbatim: "Không có mục nào.")
                .font(OpenClawType.subhead).foregroundStyle(OpenClawBrand.textSecondary)
                .frame(maxWidth: .infinity).padding(.vertical, 40)
        }
    }

    private func tab(_ title: String, history: Bool) -> some View {
        let selected = self.inbox.history == history
        return Button {
            self.inbox.history = history
        } label: {
            HStack(spacing: 7) {
                Text(verbatim: title).font(OpenClawType.subheadSemiBold)
                if !history, let count = self.inbox.count {
                    Text(verbatim: "\(count)").font(OpenClawType.footnoteSemiBold)
                }
            }
            .frame(minHeight: 44)
            .overlay(alignment: .bottom) {
                if selected { Rectangle().frame(height: 2) }
            }
            .foregroundStyle(selected ? OpenClawBrand.textStrong : OpenClawBrand.textSecondary)
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct InboxChip: View {
    let title: String
    var selected = false
    var inset: CGFloat = 11
    let tap: () -> Void

    var body: some View {
        Button(action: self.tap) {
            Text(verbatim: self.title)
                .font(OpenClawType.footnoteMedium)
                .padding(.horizontal, self.inset)
                .frame(minHeight: 34)
                .foregroundStyle(self.selected ? OpenClawBrand.prominentForeground : OpenClawBrand.text)
                .background(self.selected ? OpenClawBrand.prominentFill : OpenClawBrand.surfaceMuted, in: Capsule())
        }
        .accessibilityAddTraits(self.selected ? .isSelected : [])
    }
}

struct InboxFlow: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rects = self.layout(width, subviews)
        return CGSize(
            width: width.isFinite ? width : rects.map(\.maxX).max() ?? 0,
            height: rects.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, rect) in zip(subviews, self.layout(bounds.width, subviews)) {
            view.place(
                at: CGPoint(x: bounds.minX + rect.minX, y: bounds.minY + rect.minY),
                proposal: ProposedViewSize(rect.size))
        }
    }

    private func layout(_ width: CGFloat, _ views: Subviews) -> [CGRect] {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var bottom: CGFloat = 0
        return views.map { view in
            let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width {
                x = 0
                y = bottom + 7
            }
            let rect = CGRect(x: x, y: y, width: size.width, height: size.height)
            x = rect.maxX + 7
            bottom = max(bottom, rect.maxY)
            return rect
        }
    }
}
