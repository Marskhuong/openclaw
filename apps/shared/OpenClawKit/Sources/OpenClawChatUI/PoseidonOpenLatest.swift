import Foundation

/// The chat on screen was picked again in a list of chats (PO brief 0201-2239): it opens like any other, at its
/// newest message. Nothing else sends this, so coming back to the app never moves someone who is reading.
public enum PoseidonOpenLatest {
    static let name = Notification.Name("PoseidonOpenLatest")

    @MainActor
    public static func show(_ viewModel: OpenClawChatViewModel) {
        NotificationCenter.default.post(name: self.name, object: viewModel)
    }
}
