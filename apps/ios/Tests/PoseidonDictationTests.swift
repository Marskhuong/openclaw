import AVFAudio
import Foundation
import OpenClawChatUI
import Testing
@testable import OpenClaw

@MainActor
struct PoseidonDictationTests {
    private static let page = Data(#"""
    {"now":1,"counts":{"work":1,"history":0},"items":[{"id":"1","kind":"note","title":"A","summary":"","source":"",
    "createdAt":1,"reviewDue":false,"pending":null,"url":null,"attachments":[],"actions":["discuss"]}]}
    """#.utf8)

    @Test func `words survive a recogniser that starts over, repeats or ends empty`() {
        var words = DictationWords()
        words.receive("xin", segmentEnded: false)
        words.receive("xin chào", segmentEnded: true)
        words.receive("Lana ơi", segmentEnded: false)
        #expect(words.text == "xin chào Lana ơi")
        words.receive("", segmentEnded: true)
        #expect(words.text == "xin chào Lana ơi")
        words.receive("xin chào Lana ơi, xem giúp", segmentEnded: true)
        #expect(words.text == "xin chào Lana ơi, xem giúp")
    }

    @Test func `a Vietnamese keyboard makes Automatic listen in Vietnamese`() {
        #expect(PoseidonDictation.candidates(["en-US", "vi-VN"]).first == "vi-VN")
        #expect(PoseidonDictation.candidates(["en-US"]) == ["en-US"])
    }

    @Test func `only zeros are not sound`() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8))
        buffer.frameLength = 8
        for index in 0..<8 {
            buffer.floatChannelData?[0][index] = 0
        }
        let sound = DictationSound()
        sound.note(buffer)
        #expect(!sound.heard)
        buffer.floatChannelData?[0][3] = 0.0001
        sound.note(buffer)
        #expect(sound.heard)
    }

    @Test func `no sound opens the microphone once more, then says why`() async throws {
        let dictation = PoseidonDictation()
        var opened = 0
        var ended = 0
        dictation.begin(restart: { opened += 1 }, end: { ended += 1 })
        try await Task.sleep(for: .milliseconds(5200))
        #expect(opened == 1)
        #expect(ended == 1)
        #expect(dictation.failure == PoseidonDictation.silent)
        dictation.close()
    }

    @Test func `recogniser errors end the capture and give a reason unless there are words`() {
        let none = PoseidonDictation()
        #expect(none.receive(nil, segmentEnded: false, isFinal: false, error: NSError(domain: "x", code: 1101)))
        #expect(none.failure?.contains("báo lỗi") == true)
        let some = PoseidonDictation()
        #expect(!some.receive("xin chào", segmentEnded: false, isFinal: false, error: nil))
        #expect(some.receive(nil, segmentEnded: false, isFinal: false, error: NSError(domain: "x", code: 1101)))
        #expect(some.failure != nil)
        #expect(some.words.text == "xin chào")
    }

    @Test func `after Stop the words are enough`() {
        let dictation = PoseidonDictation()
        _ = dictation.receive("xin chào", segmentEnded: false, isFinal: false, error: nil)
        dictation.finalize {}
        #expect(dictation.receive(nil, segmentEnded: false, isFinal: false, error: NSError(domain: "x", code: 1110)))
        #expect(dictation.failure == nil)
        dictation.close()
    }

    @Test func `a dictation cut short keeps its words and says why`() async throws {
        let row = try InboxEntry(
            item: JSONDecoder().decode(InboxPage<InboxItem>.self, from: Self.page).items[0],
            api: InboxFixture().api)
        row.draft = "Lana ơi,"
        let control = OpenClawChatDictationControl(
            phase: .idle, isAvailable: true, partialTranscript: "", level: 0,
            start: { throw PoseidonDictationStopped(words: "xem giúp", reason: "Cuộc gọi vừa lấy micro.") },
            finish: {}, cancel: {})
        let dictation = InboxDictation()
        dictation.start(control, into: row)
        await dictation.task?.value
        #expect(row.draft == "Lana ơi, xem giúp")
        #expect(dictation.error == "Cuộc gọi vừa lấy micro.")
    }

    @Test func `words go after what is typed`() {
        #expect(InboxDictation.join("", "chào") == "chào")
        #expect(InboxDictation.join("Lana ơi", "xem") == "Lana ơi xem")
    }
}
