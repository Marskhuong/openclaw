import OpenClawKit
import SwiftUI
import UIKit
import XCTest
@testable import OpenClaw
@testable import OpenClawChatUI

/// The two watchdog reports of 02/01/2027: SwiftUI turned interaction off on a text view that had the keyboard,
/// so UIKit gave the keyboard up in the middle of SwiftUI's own render, and the main thread never came back.
@MainActor
final class PoseidonKeyboardTests: XCTestCase {
    func testSendingFromTheDiscussionKeepsTheKeyboard() async throws {
        let inbox = PoseidonInbox()
        await inbox.connect(InboxFixture().api)
        let row = try XCTUnwrap(inbox.rows.first)
        row.toggle(.discuss)
        inbox.toggle(row.id)
        row.panel = .discuss
        let app = NodeAppModel(audioAdmissionInitiallyAllowed: false)
        let screen = PoseidonInboxScreen(inbox: inbox).environment(app).environment(\.scenePhase, .active)
        try await self.withKeyboard(screen) { field in
            for busy in [true, false, true, false] {
                row.busy = busy
                try await Task.sleep(for: .milliseconds(700))
            }
            XCTAssertTrue(field.isFirstResponder)
        }
    }

    /// The PO's own steps: write, send, wait for the answer. A watchdog ends the run if the main thread stops.
    func testSendingARealMessageNeverStopsTheApp() async throws {
        let fixture = InboxFixture()
        let inbox = PoseidonInbox()
        await inbox.connect(InboxAPI { method, params in
            try await Task.sleep(for: .milliseconds(400))
            return try await fixture.api.request(method, params)
        })
        let row = try XCTUnwrap(inbox.rows.first)
        inbox.toggle(row.id)
        row.panel = .discuss
        let app = NodeAppModel(audioAdmissionInitiallyAllowed: false)
        let screen = Color.clear.fullScreenCover(isPresented: .constant(true)) { PoseidonInboxScreen(inbox: inbox) }
            .environment(app).environment(\.scenePhase, .active)
        let beat = Beat()
        try await self.withKeyboard(screen, settle: .seconds(2)) { field in
            for round in 0..<3 {
                field
                    .insertText(
                        "Phân tích giúp video này, nói rõ các đoạn đáng chú ý và phần nào áp dụng được \(round)")
                try await Task.sleep(for: .milliseconds(500))
                await row.send(row.draft, in: inbox, fromComposer: true)
                try await Task.sleep(for: .seconds(2))
                field.becomeFirstResponder()
            }
        }
        beat.stop()
        print("KB longest stop of the main thread: \(beat.longest) s")
        XCTAssertLessThan(beat.longest, 2)
    }

    func testOpeningTheSidebarOverAFocusedComposer() async throws {
        let state = ShellState()
        try await self.withKeyboard(NavigationStack { ComposerShell() }
            .allowsHitTesting(true).modifier(Covered(state: state)))
        { _ in
            for covered in [true, false, true, false] {
                state.covered = covered
                try await Task.sleep(for: .milliseconds(700))
            }
        }
    }

    /// The whole app with its own chat: the sidebar opened with the keyboard up.
    func testTheAppsOwnSidebarOverItsComposer() async throws {
        let app = NodeAppModel(audioAdmissionInitiallyAllowed: false)
        app.enterScreenshotFixtureMode()
        let tabs = RootTabs()
        let state = Mirror(reflecting: tabs)
        let sidebar = try XCTUnwrap(
            state.descendant("_sidebarPresentation", "_value") as? RootSidebarPresentation)
        let root = tabs.environment(AppAppearanceModel()).environment(app).environment(app.voiceWake)
            .environment(GatewayConnectionController(appModel: app, startDiscovery: false))
        try await self.withKeyboard(root, settle: .seconds(3)) { field in
            XCTAssertTrue(field is ChatComposerUITextView)
            for _ in 0..<2 {
                XCTAssertTrue(field.isFirstResponder)
                // What `RootTabs.setSidebarPresented` does first; without this line the test fails as the app did.
                UIApplication.shared.sendAction(
                    #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                sidebar.isPresented = true
                try await Task.sleep(for: .seconds(1))
                sidebar.isPresented = false
                try await Task.sleep(for: .seconds(1))
                field.becomeFirstResponder()
                try await Task.sleep(for: .milliseconds(600))
            }
        }
    }

    private func withKeyboard(
        _ view: some View,
        settle: Duration = .milliseconds(800),
        _ body: (UITextView) async throws -> Void) async throws
    {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        try await Task.sleep(for: settle)
        let field = try XCTUnwrap(self.textViews(window).first { $0.isEditable })
        let shown = self.expectation(forNotification: UIResponder.keyboardDidShowNotification, object: nil)
        XCTAssertTrue(field.becomeFirstResponder())
        await self.fulfillment(of: [shown], timeout: 5)
        ResignWatch.start()
        defer { ResignWatch.stop() }
        try await body(field)
        XCTAssertEqual(ResignWatch.insideRender, [], "the keyboard was given up inside SwiftUI's render")
    }

    private func textViews(_ view: UIView) -> [UITextView] {
        (view as? UITextView).map { [$0] } ?? view.subviews.flatMap(self.textViews)
    }
}

@MainActor @Observable
private final class ShellState {
    var covered = false
}

private struct Covered: ViewModifier {
    let state: ShellState

    func body(content: Content) -> some View {
        content.allowsHitTesting(!self.state.covered)
    }
}

private struct ComposerShell: View {
    @State private var text = "xin chào"

    var body: some View {
        ChatComposerTextViewIOS(
            text: self.$text, focusRequested: false, isEnabled: true, minHeight: 40, maxHeight: 200,
            onFocusChange: { _ in }, onHistoryUp: { _ in false }, onHistoryDown: { false })
            .frame(height: 60)
            .frame(maxHeight: .infinity)
    }
}

/// Records each time a text view gives up the keyboard because its interaction was turned off.
@MainActor
private enum ResignWatch {
    static var insideRender: [String] = []
    private static let pair = (
        class_getInstanceMethod(UITextView.self, #selector(UITextView.resignFirstResponder))!,
        class_getInstanceMethod(UITextView.self, #selector(UITextView.poseidon_resign))!)

    static func start() {
        self.insideRender = []
        method_exchangeImplementations(self.pair.0, self.pair.1)
    }

    static func stop() {
        method_exchangeImplementations(self.pair.0, self.pair.1)
    }
}

extension UITextView {
    @objc fileprivate func poseidon_resign() -> Bool {
        let stack = Thread.callStackSymbols
        if stack.contains(where: { $0.contains("setUserInteractionEnabled") || $0.contains("UpdateGroup") }) {
            ResignWatch.insideRender.append(stack.prefix(30).map { String($0.dropFirst(4)) }.joined(separator: "\n"))
        }
        return self.poseidon_resign()
    }
}

/// Measures how long the main thread goes without answering, from a thread of its own.
private final class Beat: @unchecked Sendable {
    private let lock = NSLock()
    private var last = Date.now, worst = 0.0, running = true
    var longest: Double {
        self.lock.withLock { self.worst }
    }

    init() {
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] timer in
            guard let self else { return timer.invalidate() }
            self.lock.withLock { self.worst = max(self.worst, -self.last.timeIntervalSinceNow)
                self.last = .now
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        Thread.detachNewThread { [weak self] in
            while let self, self.lock.withLock({ self.running }) {
                if self.lock.withLock({ -self.last.timeIntervalSinceNow }) > 15 {
                    fatalError("KB the main thread has been stuck for 15 s")
                }
                Thread.sleep(forTimeInterval: 0.5)
            }
        }
    }

    func stop() {
        self.lock.withLock { self.running = false }
    }
}
