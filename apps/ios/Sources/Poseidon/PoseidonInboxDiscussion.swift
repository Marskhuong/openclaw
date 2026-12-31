import OpenClawChatUI
import SwiftUI

struct PoseidonInboxDiscussion: View {
    @Environment(\.scenePhase) private var phase
    let inbox: PoseidonInbox
    @Bindable var row: InboxEntry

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
                            Text(verbatim: line.text)
                                .font(OpenClawType.footnote)
                                .textSelection(.enabled)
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
                .frame(maxHeight: 190)
            }
            ForEach(self.row.questions) { card in
                self.question(card)
            }
            if self.row.running, self.row.questions.isEmpty {
                ProgressView { Text(verbatim: "Lana đang trả lời…").font(OpenClawType.caption) }
                    .controlSize(.small)
            }
            HStack {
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
                .disabled(self.row.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(12)
        .overlay { RoundedRectangle(cornerRadius: 14).stroke(OpenClawBrand.border) }
        .task(id: self.phase == .active ? self.row.revision : nil) {
            if self.phase == .active { await self.row.observe(in: self.inbox) }
        }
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
