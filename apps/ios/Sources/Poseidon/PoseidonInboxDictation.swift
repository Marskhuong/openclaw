import OpenClawChatUI
import SwiftUI

/// The record button of «Thảo luận với Lana»: the composer's own dictation, with the words put after what is typed.
/// It never sends. «Hủy» leaves the draft as it was.
@MainActor
@Observable
final class InboxDictation {
    private(set) var task: Task<Void, Never>?
    private(set) var error: String?

    func start(_ control: OpenClawChatDictationControl, into row: InboxEntry) {
        guard self.task == nil else { return }
        self.error = nil
        self.task = Task {
            defer { self.task = nil }
            do {
                let words = try await control.start()
                guard !Task.isCancelled, let words, !words.isEmpty else { return }
                row.draft = Self.join(row.draft, words)
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                if let stopped = error as? PoseidonDictationStopped {
                    row.draft = Self.join(row.draft, stopped.words)
                }
                self.error = error.localizedDescription
            }
        }
    }

    func cancel(_ control: OpenClawChatDictationControl) {
        guard let task else { return }
        task.cancel()
        control.cancel()
    }

    static func join(_ typed: String, _ words: String) -> String {
        typed.isEmpty || typed.last?.isWhitespace == true ? typed + words : "\(typed) \(words)"
    }
}

struct PoseidonInboxDictationBar: View {
    let dictation: InboxDictation
    let control: OpenClawChatDictationControl

    private var label: String {
        if !self.control.partialTranscript.isEmpty { return self.control.partialTranscript }
        return switch self.control.phase {
        case .listening: "Đang nghe…"
        case .processing: "Đang chuyển thành chữ…"
        default: "Đang mở micro…"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "waveform", variableValue: self.control.level)
                    .foregroundStyle(OpenClawBrand.danger)
                Text(verbatim: self.label).font(OpenClawType.footnote)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("Poseidon.Inbox.Dictation.Words")
            }
            HStack {
                InboxChip(title: "Hủy") { self.dictation.cancel(self.control) }
                InboxChip(title: "Dừng", selected: true) { self.control.finish() }
                    .disabled(self.control.phase != .listening)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(OpenClawBrand.surfaceMuted, in: .rect(cornerRadius: 12))
    }
}

extension EnvironmentValues {
    /// Another place to read pictures from; nil means the connected Gateway.
    @Entry var inboxPictures: (any OpenClawChatImageTransport)?
}

/// A picture Lana sent, from the chat's own image store. A tap opens it large.
struct PoseidonInboxPicture: View {
    @Environment(NodeAppModel.self) private var app
    @Environment(\.inboxPictures) private var source
    let sessionKey: String
    let id: String
    let alt: String
    let size: CGSize
    let open: (UIImage) -> Void
    @State private var image: UIImage?
    @State private var failed = false
    @State private var tries = 0

    var body: some View {
        Button {
            if let image { self.open(image) } else if self.failed { self.failed = false
                self.tries += 1
            }
        } label: {
            ZStack {
                OpenClawBrand.surfaceMuted
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                } else if self.failed {
                    Text(verbatim: "Chưa tải được ảnh. Chạm để tải lại.").font(OpenClawType.caption).padding(8)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .aspectRatio(self.size, contentMode: .fit)
            .frame(maxWidth: self.size.width > self.size.height ? 300 : 150)
            .clipShape(.rect(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(verbatim: self.alt.isEmpty ? "Ảnh Lana gửi" : self.alt))
        .task(id: "\(self.tries):\(self.app.isOperatorGatewayConnected)") { await self.load() }
    }

    private func load() async {
        guard self.image == nil else { return }
        let source = self.source ?? self.app.makeChatTransport() as? any OpenClawChatImageTransport
        guard let transport = source else {
            self.failed = true
            return
        }
        await transport
            .displayImage(sessionKey: self.sessionKey, artifactID: self.id, variant: .intermediate) { update in
                switch update {
                case let .image(pixels, _):
                    self.image = UIImage(cgImage: pixels)
                    self.failed = false
                case .removed, .unavailable: self.failed = self.image == nil
                }
            }
    }
}
