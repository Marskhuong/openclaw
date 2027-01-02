import AVFAudio
import OpenClawKit
import SwiftUI

struct InboxPhotoCover: View {
    let photo: UIImage?
    let close: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let photo {
                Image(uiImage: photo).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Button(action: self.close) {
                Image(systemName: "xmark.circle.fill").imageScale(.large).padding()
                    .foregroundStyle(.white, .black.opacity(0.7))
            }
            .accessibilityLabel(Text(verbatim: "Đóng ảnh"))
        }
    }
}

struct PoseidonInboxRow: View {
    @Environment(NodeAppModel.self) private var app
    let inbox: PoseidonInbox
    @Bindable var row: InboxEntry
    @State private var customDate = false
    @State private var date = Date.now.addingTimeInterval(3600)
    @State private var photo: UIImage?
    @State private var player: AVAudioPlayer?

    private var expanded: Bool {
        self.inbox.expanded == self.row.id
    }

    private var viewing: Bool {
        self.inbox.viewer.id == self.row.id
    }

    private var item: InboxItem {
        self.row.item
    }

    /// A work sent back from «Công việc» links to its thread, which opens in the app's own chat.
    private var thread: PoseidonThreadLink? {
        guard let text = self.item.url, let url = URL(string: text) else { return nil }
        return PoseidonWork.thread(in: url, gateway: PoseidonWork.url(config: self.app.activeGatewayConnectConfig))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                self.inbox.toggle(self.row.id)
            } label: {
                self.header.contentShape(Rectangle())
            }
            if self.expanded {
                if !self.item.summary.isEmpty {
                    Text(verbatim: self.item.summary)
                        .font(OpenClawType.subhead)
                        .foregroundStyle(OpenClawBrand.text)
                        .textSelection(.enabled)
                }
                InboxFlow {
                    ForEach(self.row.actions) { action in
                        self.actionButton(action)
                        if action == .link, self.item.url != nil, self.thread == nil { self.viewButton }
                    }
                }
                .disabled(self.row.busy)
                if self.viewing {
                    PoseidonInboxViewerPanel(viewer: self.inbox.viewer, item: self.item) {
                        Task { await self.open(.link) }
                    }
                }
                if let player = self.player {
                    Button {
                        player.stop()
                        self.player = nil
                    } label: {
                        Label { Text(verbatim: "Dừng ghi âm").font(OpenClawType.footnote) }
                            icon: { Image(systemName: "stop.circle") }
                    }
                }
                // Never `.disabled` around a text field: with the keyboard up, UIKit gives it up inside SwiftUI's
                // render and the app can hang for good (watchdog reports of 02/01). Each action checks `busy`.
                self.panel
                if self.row.busy { ProgressView().controlSize(.small) }
                if let error = self.row.error {
                    Text(verbatim: error).font(OpenClawType.footnote).foregroundStyle(OpenClawBrand.danger)
                }
            }
        }
        .padding(.vertical, 15)
        .onChange(of: self.expanded) { _, expanded in
            if !expanded { self.stopAudio() }
        }
        .onDisappear { self.stopAudio() }
        .fullScreenCover(isPresented: Binding(
            get: { self.photo != nil },
            set: { if !$0 { self.photo = nil } }))
        {
            InboxPhotoCover(photo: self.photo) { self.photo = nil }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: self.item.symbol)
                .inboxKindTile(self.item.kind)
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: self.item.title).font(OpenClawType.headline)
                    .multilineTextAlignment(.leading)
                let kind = InboxKind(rawValue: self.item.kind)?.title ?? "Tệp"
                Text(verbatim: "\(kind) · \(self.item.source)")
                    .font(OpenClawType.footnote).foregroundStyle(OpenClawBrand.textSecondary)
                if self.item.reviewDue { self.inboxTag("↻ Đến hẹn xem lại", color: OpenClawBrand.ok) }
                if let text = self.item.pending?.text { self.inboxTag(text, color: OpenClawBrand.warn) }
            }
            Spacer(minLength: 0)
            Image(systemName: self.expanded ? "chevron.up" : "chevron.down")
                .imageScale(.small).foregroundStyle(OpenClawBrand.textSecondary).padding(.top, 5)
        }
    }

    private func inboxTag(_ title: String, color: Color) -> some View {
        Text(verbatim: title).font(OpenClawType.captionMedium).foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 3).background(color.opacity(0.09), in: Capsule())
    }

    private func actionButton(_ action: InboxAction) -> some View {
        Button {
            switch action {
            case .link, .photo, .audio:
                Task { await self.open(action) }
            default:
                self.row.toggle(action)
            }
        } label: {
            self.actionLabel(
                action.presentation.label,
                symbol: action.presentation.symbol,
                color: action == .discard ? OpenClawBrand.danger : OpenClawBrand.textStrong,
                selected: self.row.panel == action)
        }
    }

    private var viewButton: some View {
        Button {
            if self.viewing {
                self.inbox.viewer.stop()
            } else {
                self.stopAudio()
                self.inbox.viewer.start(self.row)
            }
        } label: {
            self.actionLabel(
                "Xem tại đây", symbol: "play.rectangle", color: OpenClawBrand.textStrong, selected: self.viewing)
        }
        .accessibilityAddTraits(self.viewing ? .isSelected : [])
    }

    private func actionLabel(_ title: String, symbol: String, color: Color, selected: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).imageScale(.small)
            Text(verbatim: title).font(OpenClawType.footnoteMedium)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 10)
        .frame(minHeight: 40)
        .background(selected ? OpenClawBrand.selection : .clear, in: .rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).stroke(OpenClawBrand.border) }
        .contentShape(Rectangle())
    }

    @ViewBuilder private var panel: some View {
        switch self.row.panel {
        case .now, .discard:
            let discard = self.row.panel == .discard
            VStack(alignment: .leading, spacing: 8) {
                if discard {
                    Text(verbatim: "Bỏ “\(self.item.title)” khỏi Inbox?").font(OpenClawType.subhead)
                }
                HStack {
                    if !discard { Text(verbatim: "Đang làm ·").font(OpenClawType.subhead) }
                    InboxChip(title: discard ? "Bỏ" : "Đã xong", selected: true) {
                        Task { await self.row.confirm(discard ? .discard : .now, in: self.inbox) }
                    }
                    InboxChip(title: "Hủy") { self.row.panel = nil }
                }
            }
        case .later: self.reminders
        case .task: self.taskForm
        case .save:
            InboxFlow {
                ForEach(InboxCategory.allCases, id: \.self) { category in
                    InboxChip(title: category.rawValue) {
                        Task { await self.row.send(category.message, in: self.inbox) }
                    }
                }
            }
        case .discuss: PoseidonInboxDiscussion(inbox: self.inbox, row: self.row)
        default: EmptyView()
        }
    }

    private var reminders: some View {
        VStack(alignment: .leading) {
            InboxFlow {
                ForEach(InboxReminder.allCases, id: \.self) { choice in
                    InboxChip(title: choice.rawValue) {
                        let date = choice.date(from: .now)
                        Task { await self.row.confirm(.later, in: self.inbox, until: date) }
                    }
                    .disabled(choice.date(from: .now) == nil)
                    .opacity(choice.date(from: .now) == nil ? 0.45 : 1)
                }
                InboxChip(title: "Chọn ngày giờ…", selected: self.customDate) { self.customDate.toggle() }
            }
            if self.customDate {
                DatePicker(selection: self.$date, in: Date.now...) { Text(verbatim: "Giờ Việt Nam") }
                    .labelsHidden()
                    .environment(\.timeZone, InboxReminder.calendar.timeZone)
                    .environment(\.locale, Locale(identifier: "vi_VN"))
                InboxChip(title: "Hẹn xem lại", selected: true) {
                    Task { await self.row.confirm(.later, in: self.inbox, until: self.date) }
                }
            }
        }
    }

    private var taskForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField(text: self.$row.task.title, axis: .vertical) { Text(verbatim: "Tên task") }
                .font(OpenClawType.subhead).textFieldStyle(.roundedBorder)
            InboxFlow {
                ForEach(InboxDeadline.allCases, id: \.self) { option in
                    InboxChip(
                        title: option.rawValue,
                        selected: self.row.task.custom.isEmpty && self.row.task.deadline == option)
                    {
                        self.row.task.deadline = option
                        self.row.task.custom = ""
                    }
                }
            }
            TextField(text: self.$row.task.custom) { Text(verbatim: "thứ Sáu 9h") }
                .font(OpenClawType.subhead).textFieldStyle(.roundedBorder)
            Button {
                let message = self.row.task.message
                Task { await self.row.send(message, in: self.inbox) }
            } label: {
                Text(verbatim: "Tạo task “\(self.row.task.name)” · \(self.row.task.when)")
                    .font(OpenClawType.subheadSemiBold).multilineTextAlignment(.leading)
                    .foregroundStyle(OpenClawBrand.prominentForeground)
                    .padding(12).background(OpenClawBrand.prominentFill, in: .rect(cornerRadius: 12))
            }
            .disabled(self.row.task.name.isEmpty)
        }
    }

    private func stopAudio() {
        self.player?.stop()
        self.player = nil
    }

    private func open(_ action: InboxAction) async {
        await self.row.perform(in: self.inbox) {
            if action == .link {
                if let thread = self.thread {
                    self.app.openChat(sessionKey: thread.sessionKey)
                    self.inbox.presented = false
                    return
                }
                guard let text = self.item.url, let url = URL(string: text),
                      ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host != nil,
                      await UIApplication.shared.open(url) else { throw InboxError(message: "Không mở được link.") }
                return
            }
            self.inbox.viewer.stop() // one thing plays at a time
            let data = try await self.row.media(action)
            guard self.expanded, self.inbox.presented else { return }
            if action == .photo {
                guard let photo = UIImage(data: data) else { throw InboxError(message: "Không mở được ảnh.") }
                self.photo = photo
            } else {
                self.stopAudio()
                let player = try AVAudioPlayer(data: data)
                guard player.play() else { throw InboxError(message: "Không phát được ghi âm.") }
                self.player = player
            }
        }
    }
}
