import AVFAudio
import OpenClawKit
import os
import Speech

/// Composer dictation that never fails silently (PO brief 0201-1010). `TalkModeManager` owns the microphone and
/// calls in here for what upstream left out: whether sound arrives, what ended the capture, which language, and the
/// last words.
@MainActor
final class PoseidonDictation {
    enum Stage { case listening, finalizing }

    /// The recogniser takes about a minute per request; the capture ends, with its words, just before.
    static let longest: TimeInterval = 55
    /// Without sound by then the audio input is opened once more, and by the second mark the PO is told.
    static let soundMarks: (retry: Duration, giveUp: Duration) = (.milliseconds(1500), .milliseconds(3000))
    /// How long «Stop» waits for the recogniser's last words.
    static let lastWords: Duration = .seconds(3)

    private(set) var stage = Stage.listening
    private(set) var failure: String?
    private(set) var words = DictationWords()
    let sound = DictationSound()
    private var tasks: [Task<Void, Never>] = []
    private var observers: [NSObjectProtocol] = []

    func begin(restart: @escaping @MainActor () throws -> Void, end: @escaping @MainActor () -> Void) {
        self.tasks = [Task { [weak self] in
            for mark in [Self.soundMarks.retry, Self.soundMarks.giveUp] {
                do { try await Task.sleep(for: mark) } catch { return }
                guard let self, self.stage == .listening, !self.sound.heard else { return }
                GatewayDiagnostics.log("dictation: no sound \(self.sound.summary)")
                if mark == Self.soundMarks.retry { self.reopen(restart, end) } else { self.fail(Self.silent, end) }
            }
        }]
        self.observe(AVAudioSession.interruptionNotification) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard raw == AVAudioSession.InterruptionType.began.rawValue else { return nil }
            return { self?.fail("Cuộc gọi hoặc ứng dụng khác vừa lấy micro.", end) }
        }
        // Headphones, the end of a voice chat or another app change the input: the running engine then hears nothing.
        self.observe(.AVAudioEngineConfigurationChange) { [weak self] note in
            let changed = (note.object as AnyObject?).map(ObjectIdentifier.init)
            return { if let self, changed == self.engine { self.reopen(restart, end) } }
        }
        self.observe(AVAudioSession.mediaServicesWereResetNotification) { [weak self] _ in
            { self?.reopen(restart, end) }
        }
    }

    /// The engine of the current capture, to tell its changes from those of other engines in the app.
    var engine: ObjectIdentifier?
    private var reopened = 0

    private func reopen(_ restart: @MainActor () throws -> Void, _ end: @MainActor () -> Void) {
        guard self.stage == .listening else { return }
        self.reopened += 1
        guard self.reopened <= 3 else { return self.fail(Self.silent, end) }
        self.words.commit()
        do { try restart() } catch { self.fail("Không mở được micro: \(error.localizedDescription)", end) }
    }

    private func observe(
        _ name: Notification.Name,
        _ read: @escaping @Sendable (Notification) -> (@MainActor @Sendable () -> Void)?)
    {
        self.observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { note in
            guard let act = read(note) else { return }
            Task { @MainActor in act() }
        })
    }

    private func fail(_ reason: String, _ end: @MainActor () -> Void) {
        guard self.failure == nil else { return }
        self.failure = reason
        end()
    }

    /// Returns true when the recogniser is done with this capture.
    func receive(_ text: String?, segmentEnded: Bool, isFinal: Bool, error: Error?) -> Bool {
        if let text { self.words.receive(text, segmentEnded: segmentEnded) }
        guard let error else { return isFinal }
        let code = (error as NSError).code
        GatewayDiagnostics.log("dictation: recogniser ended \((error as NSError).domain) \(code) \(self.sound.summary)")
        // 1110: nothing was said. Words already heard are kept; after «Stop» they are all there is, so no reason is due.
        if self.words.text.isEmpty || self.stage == .listening {
            self.failure = code == 1110 ? Self.unheard
                : "Bộ nhận giọng nói của iPhone báo lỗi: \(error.localizedDescription)"
        }
        return true
    }

    /// «Stop»: the microphone is off, the last words are still on their way.
    func finalize(timeout: @escaping @MainActor () -> Void) {
        self.stage = .finalizing
        self.tasks.append(Task {
            do { try await Task.sleep(for: Self.lastWords) } catch { return }
            timeout()
        })
    }

    func close() {
        self.tasks.forEach { $0.cancel() }
        self.tasks = []
        self.observers.forEach(NotificationCenter.default.removeObserver)
        self.observers = []
    }

    static let silent = "Micro không nhận được âm thanh. Kiểm ứng dụng khác có đang dùng micro không, rồi thử lại."
    static let unheard = "Chưa nghe ra lời nào. Nói gần micro hơn rồi thử lại."

    /// A phone in English with a Vietnamese keyboard is used to speak Vietnamese. The choice in Talk settings
    /// still wins.
    static func candidates(_ automatic: [String]) -> [String] {
        automatic.filter { $0.lowercased().hasPrefix("vi") } + automatic
    }
}

/// The words so far. The recogniser may start over after a pause; what it finished before then is kept.
struct DictationWords: Equatable {
    private var done: [String] = []
    private var current = ""

    var text: String {
        (self.done + [self.current]).filter { !$0.isEmpty }.joined(separator: " ")
    }

    mutating func receive(_ text: String, segmentEnded: Bool) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // The last result can be empty, or repeat everything said so far.
        guard !text.isEmpty else { return segmentEnded ? self.commit() : () }
        let before = self.done.joined(separator: " ")
        if !before.isEmpty, text.hasPrefix(before) { self.done = [] }
        self.current = text
        if segmentEnded { self.commit() }
    }

    mutating func commit() {
        if !self.current.isEmpty { self.done.append(self.current) }
        self.current = ""
    }
}

/// Written from the audio thread: whether the microphone gives anything but silence made of zeros.
final class DictationSound: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (buffers: 0, sound: false))

    var heard: Bool {
        self.state.withLock { $0.sound }
    }

    var summary: String {
        self.state.withLock { "buffers=\($0.buffers) sound=\($0.sound)" }
    }

    func note(_ buffer: AVAudioPCMBuffer) {
        let loud = Self.hasSound(buffer)
        self.state.withLock { $0.buffers += 1
            $0.sound = $0.sound || loud
        }
    }

    static func hasSound(_ buffer: AVAudioPCMBuffer) -> Bool {
        guard let samples = buffer.floatChannelData?[0] else { return buffer.frameLength > 0 }
        return (0..<Int(buffer.frameLength)).contains { samples[$0] != 0 }
    }
}
