import Foundation
import OpenClawKit
import SwiftUI

extension EnvironmentValues {
    /// Lets buttons in inline widgets send a visible chat message, as they do in the Control UI.
    @Entry public var openClawWidgetPromptsEnabled = false
}

enum ChatWidgetPromptPolicy {
    static let maxCharacters = 4000
    /// Marks a send as widget text. The ID survives the outbox, so a queued send keeps the mark too.
    static let sendIDPrefix = "widget-"
    private static let ignored = CharacterSet.whitespacesAndNewlines.union(.init(charactersIn: "\u{FEFF}"))
    private static let windowSeconds: TimeInterval = 60
    private static let maxPerWindow = 10
    @MainActor private static var sentAt: [String: [Date]] = [:]

    static func normalize(_ raw: String) -> String? {
        let scalars = raw.unicodeScalars.filter { scalar in
            scalar == "\n" || scalar == "\t" || scalar == "\r" || !(scalar.value < 0x20 || scalar.value == 0x7F)
        }
        let text = String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: self.ignored)
        guard !text.isEmpty, text.utf16.count <= self.maxCharacters else { return nil }
        let startsCommand = text.split(whereSeparator: \.isNewline).contains { line in
            let first = line.unicodeScalars.first {
                !self.ignored.contains($0) && $0.properties.generalCategory != .format
            }
            return first == "/" || first == "!"
        }
        return startsCommand ? nil : text
    }

    @MainActor
    static func admit(_ key: String, now: Date = Date()) -> Bool {
        self.sentAt = self.sentAt
            .mapValues { $0.filter { now.timeIntervalSince($0) < self.windowSeconds } }
            .filter { !$0.value.isEmpty }
        guard self.sentAt[key, default: []].count < self.maxPerWindow else { return false }
        self.sentAt[key, default: []].append(now)
        return true
    }
}

#if canImport(WebKit) && os(iOS)
import UIKit
import WebKit

@MainActor
final class ChatWidgetPromptBridge: NSObject, WKScriptMessageHandlerWithReply {
    typealias Send = @MainActor (String) async -> Bool

    private static let handlerName = "openclawWidgetPrompt"
    private static let world = WKContentWorld.world(name: "openclaw-widget-prompt")
    private let send: Send
    private var isSending = false

    init(send: @escaping Send) {
        self.send = send
    }

    /// Only the isolated world can reach the native handler, and it reads user activation from its own
    /// untouched globals, so widget code cannot send without a tap.
    func install(in controller: WKUserContentController) {
        controller.addScriptMessageHandler(self, contentWorld: Self.world, name: Self.handlerName)
        controller.addUserScript(WKUserScript(
            source: Self.hostScript, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: Self.world))
        controller.addUserScript(WKUserScript(
            source: Self.pageScript, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
    }

    func userContentController(
        _: WKUserContentController,
        didReceive message: WKScriptMessage) async -> (Any?, String?)
    {
        guard message.frameInfo.isMainFrame, let webView = message.webView,
              webView.window?.windowScene?.activationState == .foregroundActive,
              let raw = message.body as? String, let text = ChatWidgetPromptPolicy.normalize(raw),
              !self.isSending
        else { return (false, nil) }
        self.isSending = true
        defer { self.isSending = false }
        return await (self.send(text), nil)
    }

    private static let hostScript = """
    (() => {
      const handler = window.webkit.messageHandlers.\(handlerName);
      document.addEventListener("openclaw:widget-prompt", async event => {
        let id, text;
        try { ({ id, text } = JSON.parse(event.detail)); } catch { return; }
        let ok = false;
        if (navigator.userActivation?.isActive === true && typeof text === "string") {
          try { ok = await handler.postMessage(text) === true; } catch {}
        }
        const detail = JSON.stringify({ id, ok });
        document.dispatchEvent(new CustomEvent("openclaw:widget-prompt-result", { detail }));
      });
    })();
    """

    private static let pageScript = """
    (() => {
      const pending = new Map();
      let sequence = 0;
      document.addEventListener("openclaw:widget-prompt-result", event => {
        const { id, ok } = JSON.parse(event.detail);
        pending.get(id)?.(ok);
        pending.delete(id);
      });
      const send = text => new Promise(resolve => {
        const id = ++sequence;
        pending.set(id, resolve);
        document.dispatchEvent(
          new CustomEvent("openclaw:widget-prompt", { detail: JSON.stringify({ id, text: String(text) }) }));
      });
      const define = (name, value) =>
        Object.defineProperty(window, name, { value, writable: false, configurable: false });
      define("openclaw", Object.freeze({ prompt: Object.freeze({ send }) }));
      define("sendPrompt", text => { void send(text); });
    })();
    """
}
#endif
