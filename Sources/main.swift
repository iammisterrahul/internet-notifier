import AppKit
import Network
import ServiceManagement
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    private var tracker = ConnectionTracker()
    private let pathMonitor = NWPathMonitor()
    private var hasNetwork = true
    private var timer: Timer?
    private var checkID = 0
    private var asleep = false
    private var notificationsAllowed = true

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let statusLine = NSMenuItem(title: "Checking…", action: nil, keyEquivalent: "")
    private let permissionItem = NSMenuItem(title: "Notifications are off. Open Settings…", action: #selector(openNotificationSettings), keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")

    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 5
        c.timeoutIntervalForResource = 6
        c.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: c)
    }()

    /// Online if any of these answers. HTTPS means a Wi-Fi login page can't pass as the internet.
    /// For testing, launch with: --args -probeURL http://127.0.0.1:8000
    private let probes: [URL] = {
        if let s = UserDefaults.standard.string(forKey: "probeURL"), let u = URL(string: s) { return [u] }
        return ["https://captive.apple.com/hotspot-detect.html", "https://www.gstatic.com/generate_204"]
            .map { URL(string: $0)! }
    }()

    func applicationDidFinishLaunching(_ note: Notification) {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, error in
            if let error { NSLog("Notification permission: \(error.localizedDescription)") }
            self.refreshPermission()
        }
        buildMenu()
        updateIcon()

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        ws.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)

        pathMonitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            self.hasNetwork = path.status != .unsatisfied
            self.schedule(after: 0.5)
        }
        pathMonitor.start(queue: .main)
        schedule(after: 0.5)
    }

    // MARK: Checking

    private func schedule(after seconds: TimeInterval) {
        guard !asleep else { return }
        timer?.invalidate()
        let t = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in self?.check() }
        t.tolerance = seconds * 0.1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func check() {
        checkID += 1
        let id = checkID
        guard hasNetwork else { return finish(id, online: false) }
        var remaining = probes.count
        for url in probes {
            session.dataTask(with: url) { _, response, _ in
                let ok = (response as? HTTPURLResponse).map { $0.statusCode < 400 } ?? false
                DispatchQueue.main.async {
                    remaining -= 1
                    if ok || remaining == 0 { self.finish(id, online: ok) }
                }
            }.resume()
        }
    }

    private func finish(_ id: Int, online: Bool) {
        guard id == checkID, !asleep else { return } // stale or already answered
        checkID += 1
        switch tracker.record(online: online, at: Date()) {
        case .wentDown:
            notify("Internet is down", hasNetwork ? "Connected to a network, but the internet isn't reachable." : "This Mac isn't connected to a network.")
        case .cameBack(let after):
            notify("Internet is back", "It was down for \(describe(duration: after)).")
        case nil: break
        }
        updateIcon()
        // Confirm a first failure quickly, watch closely while down, relax while up.
        schedule(after: online ? 10 : (tracker.state == .down ? 5 : 3))
    }

    @objc private func willSleep() {
        asleep = true
        timer?.invalidate()
        checkID += 1
    }

    @objc private func didWake() {
        asleep = false
        tracker.resetPendingFailures()
        schedule(after: 10) // give Wi-Fi time to reconnect
    }

    // MARK: Notifications

    private func notify(_ title: String, _ body: String) {
        NSLog("\(title): \(body)")
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)) {
            if let e = $0 { NSLog("Notification failed: \(e.localizedDescription)") } else { NSLog("Notification accepted") }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent n: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list, .sound])
    }

    private func refreshPermission() {
        UNUserNotificationCenter.current().getNotificationSettings { s in
            NSLog("Notification authorization status: \(s.authorizationStatus.rawValue)")
            DispatchQueue.main.async { self.permissionItem.isHidden = s.authorizationStatus != .denied }
        }
    }

    // MARK: Menu

    private func buildMenu() {
        let menu = NSMenu()
        menu.delegate = self
        statusLine.isEnabled = false
        permissionItem.isHidden = true
        menu.addItem(statusLine)
        menu.addItem(permissionItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Send Test Notification", action: #selector(sendTest), keyEquivalent: ""))
        menu.addItem(loginItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Internet Notifier", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        for item in menu.items where item.action != nil && item.action != #selector(NSApplication.terminate(_:)) { item.target = self }
        statusItem.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshPermission()
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        updateIcon()
    }

    private func updateIcon() {
        let symbol: String
        switch tracker.state {
        case .unknown: symbol = "wifi.exclamationmark"; statusLine.title = "Checking…"
        case .up: symbol = "wifi"; statusLine.title = "Internet is up"
        case .down:
            symbol = "wifi.slash"
            let time = tracker.downSince.map { DateFormatter.localizedString(from: $0, dateStyle: .none, timeStyle: .short) }
            statusLine.title = "Internet is down" + (time.map { " since \($0)" } ?? "")
        }
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: statusLine.title)
        statusItem.button?.toolTip = statusLine.title
    }

    @objc private func sendTest() { notify("Test notification", "Internet Notifier can reach you.") }

    @objc private func openNotificationSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            NSAlert(error: error).runModal()
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
