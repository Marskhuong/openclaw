import OpenClawChatUI

extension NodeAppModel {
    /// A chat picked in a list. When it is the one already on screen nothing would reopen it, so it is told to show
    /// its newest message like any other chat that opens.
    func openPickedChat(sessionKey: String, preview: OpenClawChatSessionEntry? = nil) {
        let before = self.chatPresentation.viewModel.map { ($0, $0.sessionKey) }
        self.openChat(sessionKey: sessionKey, preview: preview)
        guard let (model, key) = before, self.chatPresentation.viewModel === model, model.sessionKey == key,
              OpenClawChatSessionKey.matchesIncludingDefaultMainAlias(key, self.chatSessionKey) else { return }
        PoseidonOpenLatest.show(model)
    }
}
