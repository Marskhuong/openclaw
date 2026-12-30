import Foundation
import OpenClawKit
import Testing

struct PoseidonThreadLinkTests {
    @Test func `a thread survives the notification identifier`() {
        let key = "agent:main:dashboard:0f3c-Việc «A».b"
        let params = #"{"title":"Done","body":"x","sessionKey":"\#(key)"}"#
        let first = PoseidonThreadLink.notificationIdentifier(paramsJSON: params)
        let second = PoseidonThreadLink.notificationIdentifier(paramsJSON: params)

        #expect(PoseidonThreadLink(notificationIdentifier: first)?.sessionKey == key)
        #expect(first != second) // two notices about one thread must not replace each other
    }

    @Test(arguments: [
        nil, "not json", #"{"title":"a"}"#, #"{"sessionKey":""}"#, #"{"sessionKey":"main"}"#,
        #"{"sessionKey":"agent:main"}"#,
        #"{"sessionKey":"agent::x"}"#, #"{"sessionKey":"agent:main:a\nb"}"#, #"{"sessionKey":5}"#,
    ] as [String?])
    func `params without a full thread key keep a plain identifier`(params: String?) {
        let identifier = PoseidonThreadLink.notificationIdentifier(paramsJSON: params)
        #expect(UUID(uuidString: identifier) != nil)
        #expect(PoseidonThreadLink(notificationIdentifier: identifier) == nil)
    }

    @Test(arguments: ["", "poseidon-thread.", "poseidon-thread.id", "poseidon-thread.id.%%", "background-session-1"])
    func `other identifiers are not thread links`(identifier: String) {
        #expect(PoseidonThreadLink(notificationIdentifier: identifier) == nil)
    }
}
