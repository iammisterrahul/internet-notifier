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
exit(failed == 0 ? 0 : 1)
