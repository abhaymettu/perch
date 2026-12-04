import Foundation

// Drives LampBridge against Scripts/LampTests/stand_in_bridge.py.
// Usage: lamp-tests <work dir> <port>

let work = URL(fileURLWithPath: CommandLine.arguments[1])
let port = CommandLine.arguments[2]
var fails = 0

func check(_ name: String, _ ok: Bool) {
    print(ok ? "ok   \(name)" : "FAIL \(name)")
    if !ok { fails += 1 }
}
func write(_ name: String, _ text: String) { try! text.write(to: work.appendingPathComponent(name), atomically: true, encoding: .utf8) }
func seen() -> [String: Any] {
    let lines = (try? String(contentsOf: work.appendingPathComponent("seen.jsonl"), encoding: .utf8))?.split(separator: "\n") ?? []
    return lines.last.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:]
}

let env = ["PERCH_LAMP_URL": "http://127.0.0.1:\(port)", "PERCH_LAMP_TOKEN_FILE": work.appendingPathComponent("token").path]
check("no token file, no bridge", LampBridge.local(environment: ["PERCH_LAMP_TOKEN_FILE": work.appendingPathComponent("absent").path]) == nil)
check("a remote URL is refused", LampBridge.local(environment: env.merging(["PERCH_LAMP_URL": "http://192.168.1.5:8499"]) { $1 }) == nil)
guard let bridge = LampBridge.local(environment: env) else { print("FAIL token file present, bridge found"); exit(1) }

write("token", "first-token\n")
write("state.json", #"{"serve":"up","state":{"present":true,"power_on":true,"rgb":[0,0,0],"ww":255,"cw":0},"age_ms":400}"#)
check("reads warm white, full", await bridge.reading() == .on(.first))
let get = seen()
check("GET carries the token", get["token_ok"] as? Bool == true)
check("GET has no Origin", get["origin"] is NSNull)
check("GET goes to loopback", get["host"] as? String == "127.0.0.1:\(port)")

write("status", "VERIFIED")
let outcome = await bridge.send(LampSetting.first.command)
check("warm is sent as white 0 100", seen()["body"] as? String == #"{"args":[0,100],"cmd":"white"}"#)
check("VERIFIED is confirmed", outcome.verified && outcome.problem == nil)

write("status", "UNVERIFIED")
let unverified = await bridge.send(.off)
check("off is sent as off", seen()["body"] as? String == #"{"args":[],"cmd":"off"}"#)
check("UNVERIFIED is a problem", !unverified.verified && unverified.problem == "Not confirmed by the lamp")

write("token", "after-restart")
write("state.json", #"{"serve":"up","state":{"present":false},"age_ms":null}"#)
check("a restarted bridge's new token is picked up", await bridge.reading() == .noSignal)

let stale = LampBridge(base: bridge.base, tokenFile: work.appendingPathComponent("wrong-token"))
write("wrong-token", "nope")
check("a refused token reads as offline", await stale.reading() == .bridgeOffline)

let closed = LampBridge(base: URL(string: "http://127.0.0.1:9")!, tokenFile: bridge.tokenFile)
check("nothing listening reads as offline", await closed.reading() == .bridgeOffline)
check("nothing listening, nothing sent", await closed.send(.off).problem == "Bridge offline")

print(fails == 0 ? "all passed" : "\(fails) failed")
exit(fails == 0 ? 0 : 1)
