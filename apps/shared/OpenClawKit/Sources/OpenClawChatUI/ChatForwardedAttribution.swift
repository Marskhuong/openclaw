#if os(iOS)
import SwiftUI

struct ChatForwardedSource: Equatable {
    let name: String?
    let link: OpenClawChatSessionLink?
    /// The agent whose session sent the message, when it is another agent of this Gateway.
    var agent: OpenClawChatAgentChoice?
}

extension EnvironmentValues {
    @Entry public var openClawForwardedSession: ((OpenClawChatSessionLink) -> Void)?
}

extension OpenClawChatViewModel {
    func forwardedSource(for message: OpenClawChatMessage) -> ChatForwardedSource? {
        guard message.role == "assistant", message.isForwardedTurnBoundary else { return nil }
        let sender = message.senderSession?.dictionaryValue
        let key = ChatPayloadDecoding.trimmedNonEmptyString(sender?["sessionKey"]?.stringValue)
        let link = key.flatMap(OpenClawChatSessionLink.key)
        // A row another agent wrote into this chat (for example Poseidon's lead monitor) carries that agent's
        // name and avatar, so two agents can be told apart in one chat.
        let agentID = key.flatMap(OpenClawChatSessionKey.agentID(from:))?.lowercased()
        let agent = agentID.flatMap { id in
            id == self.selectedAgentID ? nil : self.agentChoices.first { $0.id.lowercased() == id }
        }
        let name = ChatPayloadDecoding.trimmedNonEmptyString(sender?["label"]?.stringValue)
            ?? agent?.name
            ?? key.flatMap(self.addressedChatName(for:))
            ?? key.map(ChatSessionSidebarModel.displayName(forKey:))
            ?? ChatPayloadDecoding.trimmedNonEmptyString(sender?["agentId"]?.stringValue)
        return ChatForwardedSource(name: name, link: link, agent: agent)
    }
}

struct ChatForwardedAttributionLine: View {
    @Environment(\.openClawAssistantRunContent) private var isRunContent
    @Environment(\.openClawForwardedSession) private var open
    let message: OpenClawChatMessage
    let model: OpenClawChatViewModel
    let showsAssistantAvatar: Bool

    var body: some View {
        if let source = self.model.forwardedSource(for: self.message) {
            let title = source.name.map { String(format: String(localized: "From %@"), $0) }
                ?? String(localized: "Forwarded message")
            let label = HStack(spacing: 5) {
                if let agent = source.agent {
                    ChatForwardedAgentAvatar(agent: agent)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "arrow.turn.up.right")
                        .font(OpenClawChatTypography.footnoteSemiBold)
                        .imageScale(.small)
                        .foregroundStyle(OpenClawChatTheme.muted)
                        .accessibilityHidden(true)
                }
                Text(verbatim: title)
                    .font(OpenClawChatTypography.footnoteSemiBold)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(minHeight: 44, alignment: .bottomLeading)
            Group {
                if let link = source.link, let open {
                    Button { open(link) } label: {
                        label
                            .accessibilityHidden(true)
                            .foregroundStyle(.primary)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: title))
                    .accessibilityHint(Text("Opens the source chat"))
                    .accessibilityAddTraits(.isLink)
                } else {
                    label.foregroundStyle(OpenClawChatTheme.muted)
                }
            }
            .accessibilityIdentifier("chat-forwarded-attribution")
            .padding(.leading, self.showsAssistantAvatar && !self.isRunContent ? 38 : 0)
        }
    }
}

/// The sending agent's own avatar: its inline image when it has one, otherwise its emoji or initial.
struct ChatForwardedAgentAvatar: View {
    let agent: OpenClawChatAgentChoice
    var size: CGFloat = 22

    var body: some View {
        if let source = self.agent.avatar,
           let data = OpenClawSidebarAgentAvatarSource.inlineData(source),
           let image = UIImage(data: data)
        {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: self.size, height: self.size)
                .clipShape(Circle())
        } else {
            ChatAgentAvatar(text: self.agent.avatarText, name: self.agent.displayName, tint: nil, size: self.size)
        }
    }
}
#endif
