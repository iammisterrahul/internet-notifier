import Foundation

var failed = 0
func check(_ ok: Bool, _ name: String) {
    print(ok ? "PASS" : "FAIL", name)
    if !ok { failed += 1 }
}
let t0 = Date(timeIntervalSince1970: 0)
func t(_ s: Double) -> Date { t0.addingTimeInterval(s) }

var a = ConnectionTracker()
check(a.record(online: true, at: t(0)) == nil, "silent when online at launch")
check(a.record(online: false, at: t(10)) == nil, "one failure is not an outage")
check(a.record(online: true, at: t(12)) == nil, "blip recovers silently")
check(a.record(online: false, at: t(20)) == nil, "count restarts after a blip")
check(a.record(online: false, at: t(23)) == .wentDown, "second failure in a row reports down")
check(a.record(online: false, at: t(28)) == nil, "down is reported only once")
check(a.record(online: true, at: t(85)) == .cameBack(after: 65), "back up, timed from first failure")
check(a.record(online: true, at: t(95)) == nil, "up is reported only once")

var b = ConnectionTracker()
_ = b.record(online: false, at: t(0))
check(b.record(online: false, at: t(3)) == .wentDown, "reports down when offline at launch")
b.resetPendingFailures()
check(b.record(online: true, at: t(9)) == .cameBack(after: 9), "sleep keeps a reported outage")

var c = ConnectionTracker()
_ = c.record(online: true, at: t(0))
_ = c.record(online: false, at: t(1))
c.resetPendingFailures()
check(c.record(online: false, at: t(500)) == nil, "sleep clears a half-counted outage")

check(describe(duration: 42) == "42 sec", "seconds")
check(describe(duration: 65) == "1 min 5 sec", "minutes")
check(describe(duration: 7500) == "2 hr 5 min", "hours")
// History. Uses recent times, because saving drops anything older than 90 days.
let folder = FileManager.default.temporaryDirectory.appendingPathComponent("notifier-tests-\(UUID().uuidString)")
let file = folder.appendingPathComponent("history.json")
let h0 = (Date().timeIntervalSince1970 / 300).rounded(.down) * 300 - 6000
func h(_ s: Double) -> Date { Date(timeIntervalSince1970: h0 + s) }

var store = HistoryStore(file: file)
store.recordCheck(at: h(0), responseMs: 20)
store.recordCheck(at: h(10), responseMs: 40)
check(store.data.monitored == [.init(start: h0, end: h0 + 10)], "close checks join into one span")
check(store.data.responses == [.init(time: h0, ms: 30, count: 2)], "response times are averaged")
store.recordCheck(at: h(400), responseMs: nil)
check(store.data.monitored.count == 2, "a long gap starts a new span")
store.pause()
store.recordCheck(at: h(410), responseMs: nil)
check(store.data.monitored.count == 3, "sleep starts a new span")
store.outageBegan(at: h(410), hadNetwork: true)
store.outageEnded(at: h(470))
check(store.data.outages == [.init(start: h0 + 410, end: h0 + 470, recovered: true, hadNetwork: true)], "outage is recorded")
store.outageBegan(at: h(500), hadNetwork: false)
store.recordCheck(at: h(560), responseMs: nil)
store.recordCheck(at: h(620), responseMs: nil)
store.recordSpeed(.init(time: h0 + 620, down: 50, up: 10, ping: 12)) // saves
let reopened = HistoryStore(file: file)
check(reopened.data.speeds == store.data.speeds && reopened.data.monitored == store.data.monitored, "history survives a restart")
check(reopened.data.outages.last == .init(start: h0 + 500, end: h0 + 620, recovered: false, hadNetwork: false), "quitting closes an open outage at the last check")
reopened.recordSpeed(.init(time: h0 - 91 * 86400, down: 1, up: 1, ping: 1))
check(reopened.data.speeds.count == 1, "old history is dropped")
try! Data("not json".utf8).write(to: file)
check(HistoryStore(file: file).data == History() && FileManager.default.fileExists(atPath: file.path + ".unreadable"), "an unreadable file is set aside")
try? FileManager.default.removeItem(at: folder)

exit(failed == 0 ? 0 : 1)
