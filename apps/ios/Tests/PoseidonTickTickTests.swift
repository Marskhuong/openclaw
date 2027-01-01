import Foundation
import OpenClawProtocol
import Testing
@testable import OpenClaw

@MainActor
struct PoseidonTickTickTests {
    private static let list = #"{"ok":true,"output":{"details":{"structuredContent":{"result":[]}}}}"#

    private static func kept(_ count: Int, age: Int?) -> String {
        let now = 1_800_000_000_000
        let at = age.map { "\(now - $0 * 1000)" } ?? "null"
        return #"{"ok":true,"result":{"count":\#(count),"at":\#(at),"now":\#(now),"sessionKey":"agent:main:ticktick-screen","#
            + #""calls":[{"kind":"tasks","name":"ticktick__filter_tasks","args":{"filter":{"status":[0]}}}]}}"#
    }

    @Test func `a fresh list is only counted; an old one is read again and handed over`() async {
        var calls: [String] = []
        var age: Int? = 5
        var broken = false
        let api = InboxAPI { method, params in
            if method == "tools.invoke" {
                calls.append(params["name"]?.value as? String ?? "")
                #expect(params["sessionKey"]?.value as? String == "agent:main:ticktick-screen")
                if broken { throw CancellationError() }
                return Data(Self.list.utf8)
            }
            #expect(params["pluginId"]?.value as? String == "lana-inbox")
            let action = params["actionId"]?.value as? String ?? ""
            calls.append(action)
            guard action == "ticktick.sync" else { return Data(Self.kept(3, age: age).utf8) }
            let payload = try JSONEncoder().encode(params["payload"])
            #expect(String(decoding: payload, as: UTF8.self).contains(#""json":["[]"]"#))
            return Data(#"{"ok":true,"result":{"count":0}}"#.utf8)
        }
        let count = PoseidonTickTickCount()
        await count.connect(api)
        #expect(count.value == 3)
        #expect(calls == ["ticktick.count"])

        calls = []
        age = 90
        await count.refresh(maxAge: 600)
        #expect(calls == ["ticktick.count"])
        await count.refresh()
        #expect(calls.suffix(3) == ["ticktick.count", "ticktick__filter_tasks", "ticktick.sync"])
        #expect(count.value == 0)

        broken = true
        await count.refresh()
        #expect(count.value == 3)
        await count.connect(nil)
        #expect(count.value == 0)
    }

    @Test func `no list yet shows no number until the first read`() async {
        let api = InboxAPI { method, params in
            if method == "tools.invoke" { return Data(Self.list.utf8) }
            let sync = params["actionId"]?.value as? String == "ticktick.sync"
            return Data((sync ? #"{"ok":true,"result":{"count":2}}"# : Self.kept(0, age: nil)).utf8)
        }
        let count = PoseidonTickTickCount()
        await count.connect(api)
        #expect(count.value == 2)
    }
}
