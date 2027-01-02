import OpenClawChatUI
import SwiftUI

struct PoseidonInboxDiscussion: View {
    @Environment(\.scenePhase) private var phase
    @Environment(NodeAppModel.self) private var app
    let inbox: PoseidonInbox
    @Bindable var row: InboxEntry
    @State private var dictation = InboxDictation()
    @State private var photo: UIImage?

    private var control: OpenClawChatDictationControl {
        ChatProTab.dictationControl(appModel: self.app)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(verbatim: "Thảo luận với Lana").font(OpenClawType.subheadSemiBold)
                Spacer()
                Button { self.row.panel = nil } label: {
                    Text(verbatim: "Thu gọn ⌃").font(OpenClawType.footnoteMedium)
                        .foregroundStyle(OpenClawBrand.textSecondary)
                }
            }
            if !self.row.messages.isEmpty {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(Array(self.row.messages.enumerated()), id: \.offset) { _, line in
                            self.content(line)
                                .padding(10)
                                .background(
                                    line.user ? OpenClawBrand.selection : OpenClawBrand.surfaceMuted,
                                    in: .rect(cornerRadius: 12))
                                .padding(line.user ? .leading : .trailing, 18)
                                .frame(maxWidth: .infinity, alignment: line.user ? .trailing : .leading)
                        }
                    }
                }
                .defaultScrollAnchor(.bottom)
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: 340)
            }
            ForEach(self.row.questions) { card in
                self.question(card)
            }
            if self.row.running, self.row.questions.isEmpty {
                ProgressView { Text(verbatim: "Lana đang trả lời…").font(OpenClawType.caption) }
                    .controlSize(.small)
            }
            if self.dictation.task != nil {
                PoseidonInboxDictationBar(dictation: self.dictation, control: self.control)
            } else if let error = self.dictation.error {
                Text(verbatim: error).font(OpenClawType.footnote).foregroundStyle(OpenClawBrand.danger)
            }
            HStack {
                Button { self.dictation.start(self.control, into: self.row) } label: {
                    Image(systemName: "mic").frame(width: 36, height: 36).contentShape(Rectangle())
                }
                .disabled(self.dictation.task != nil)
                .accessibilityLabel(Text(verbatim: "Ghi âm"))
                .accessibilityIdentifier("Poseidon.Inbox.Dictate")
                TextField(text: self.$row.draft, axis: .vertical) { Text(verbatim: "Nhắn Lana về mục này…") }
                    .lineLimit(1...4)
                    .font(OpenClawType.footnote)
                    .textFieldStyle(.roundedBorder)
                Button {
                    let text = self.row.draft
                    Task { await self.row.send(text, in: self.inbox, fromComposer: true) }
                } label: {
                    Text(verbatim: "Gửi ↑").font(OpenClawType.subheadSemiBold)
                        .foregroundStyle(OpenClawBrand.accent)
                        .frame(minHeight: 36)
                }
                .disabled(self.row.busy || self.row.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(12)
        .overlay { RoundedRectangle(cornerRadius: 14).stroke(OpenClawBrand.border) }
        .task(id: self.phase == .active ? self.row.revision : nil) {
            if self.phase == .active { await self.row.observe(in: self.inbox) }
        }
        .onDisappear { self.dictation.cancel(self.control) }
        .fullScreenCover(isPresented: Binding(
            get: { self.photo != nil },
            set: { if !$0 { self.photo = nil } })) { InboxPhotoCover(photo: self.photo) { self.photo = nil } }
    }

    private func content(_ line: InboxLine) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(line.parts.enumerated()), id: \.offset) { _, part in
                switch part {
                case let .text(text):
                    Text(Self.marked(text)).font(OpenClawType.footnote).textSelection(.enabled)
                case let .image(id, alt, size):
                    if let key = self.row.key {
                        PoseidonInboxPicture(sessionKey: key, id: id, alt: alt, size: size) { self.photo = $0 }
                            .id("\(key) \(id)")
                    }
                }
            }
        }
    }

    /// Headings, tables and lists as plain lines for a small panel; **bold** and links are shown as such.
    static func marked(_ text: String) -> AttributedString {
        let text = text.components(separatedBy: "\n").compactMap(self.line).joined(separator: "\n")
        return (try? AttributedString(markdown: text, options: .init(
            interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)))
            ?? AttributedString(text)
    }

    private static func line(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.contains("---"), trimmed.allSatisfy({ "|-: ".contains($0) }) { return nil }
        if trimmed.count > 1, trimmed.hasPrefix("|"), trimmed.hasSuffix("|") {
            return "• " + trimmed.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }.joined(separator: " · ")
        }
        let level = trimmed.prefix { $0 == "#" }.count
        if (1...6).contains(level), trimmed.dropFirst(level).first == " " {
            let words = trimmed.dropFirst(level).trimmingCharacters(in: .whitespaces)
            return "**\(words.replacingOccurrences(of: "**", with: ""))**"
        }
        if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") { return "• " + trimmed.dropFirst(2) }
        return line
    }

    private func question(_ card: OpenClawQuestionCardModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let message = card.record.message {
                Text(verbatim: message).font(OpenClawType.subhead)
            }
            if card.record.questions.count == 1, let question = card.record.questions.first,
               question.options.map(\.label) == ["OK", "Hủy"], question.multiselect != true,
               question.options.allSatisfy({ $0.description?.isEmpty != false && $0.value == nil })
            {
                Text(verbatim: question.question).font(OpenClawType.subheadSemiBold)
                HStack {
                    ForEach(question.options, id: \.label) { option in
                        InboxChip(title: option.label, selected: option.label == "OK") {
                            Task { await self.row.choose(option.label, for: card, in: self.inbox) }
                        }
                    }
                }
                .disabled(card.status() != .pending)
            } else {
                self.answerForm(card)
            }
        }
    }

    private func answerForm(_ card: OpenClawQuestionCardModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(card.record.questions, id: \.questionid) { question in
                Text(verbatim: question.question).font(OpenClawType.subheadSemiBold)
                ForEach(Array(question.options.enumerated()), id: \.offset) { _, option in
                    let value = option.value ?? option.label
                    let selected = card.selectedOptions[question.questionid]?.contains(value) == true
                    Button {
                        card.toggleOption(questionID: question.questionid, value: value)
                    } label: {
                        HStack {
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            VStack(alignment: .leading) {
                                Text(verbatim: option.label).font(OpenClawType.footnoteMedium)
                                if let detail = option.description, !detail.isEmpty {
                                    Text(verbatim: detail).font(OpenClawType.caption)
                                }
                            }
                        }
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
                if question.issecret != true, question.options.isEmpty || question.isother == true {
                    TextField(text: Binding(
                        get: { card.otherText[question.questionid] ?? "" },
                        set: { card.setOtherText(questionID: question.questionid, value: $0) }))
                    { Text(verbatim: "Câu trả lời") }
                        .font(OpenClawType.footnote).textFieldStyle(.roundedBorder)
                }
            }
            InboxChip(title: "Gửi câu trả lời", selected: card.canSubmit) {
                Task { await self.row.answer(card, in: self.inbox) }
            }
            .disabled(!card.canSubmit)
        }
    }
}
