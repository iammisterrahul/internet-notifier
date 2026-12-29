import AppKit
import IOKit.ps
import Network
import ServiceManagement
import SwiftUI
import UserNotifications

class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private var tracker = ConnectionTracker()
    private let pathMonitor = NWPathMonitor()
    private var hasNetwork = true
    private var timer: Timer?
    private var checkID = 0
    private var nextProbe = 0
    private var probesRunning = 0
    private var asleep = false
    private var isOn = UserDefaults.standard.object(forKey: "alertsOn") as? Bool ?? true
    private var networkName: String?
    private var lastResponseMs: Double?
    private var speedError: String?
    private let speedTest = SpeedTest()
    private let server = StatsServer()
    private let history = HistoryStore(file: AppDelegate.historyFile)
    let model = PanelModel()
    private(set) var window: NSWindow?
    let popover = NSPopover()

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 5
        c.timeoutIntervalForResource = 6
        c.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: c)
    }()

    /// Online if either of these answers. The second is asked only if the first is slow or fails. HTTPS means a Wi-Fi login page can't pass as the internet.
    /// For testing, launch with: --args -probeURL http://127.0.0.1:8000 (separate several with commas)
    private let probes: [URL] = {
        if let s = UserDefaults.standard.string(forKey: "probeURL") { return s.split(separator: ",").compactMap { URL(string: String($0)) } }
        return ["https://captive.apple.com/hotspot-detect.html", "https://www.gstatic.com/generate_204"]
            .map { URL(string: $0)! }
    }()

    private static let historyFile: URL = {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Internet Notifier")
        // Simulated outages stay out of the real history.
        let testing = UserDefaults.standard.string(forKey: "probeURL") != nil
        return folder.appendingPathComponent(testing ? "history-test.json" : "history.json")
    }()

    func applicationDidFinishLaunching(_ note: Notification) {
        requestPermission()
        connectPanel()
        updateStatus()

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        ws.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)

        pathMonitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            self.hasNetwork = path.status != .unsatisfied
            let names: [(NWInterface.InterfaceType, String)] = [(.wifi, "Wi-Fi"), (.wiredEthernet, "Ethernet"), (.cellular, "Cellular")]
            self.networkName = self.hasNetwork ? names.first { path.usesInterfaceType($0.0) }?.1 : nil
            self.schedule(after: 0.5)
        }
        pathMonitor.start(queue: .main)
        schedule(after: 0.5)

        // Show the window once so new users find the switch; later launches stay quiet.
        if !UserDefaults.standard.bool(forKey: "hasShownWindow") {
            UserDefaults.standard.set(true, forKey: "hasShownWindow")
            showWindow()
        }
    }

    func applicationWillTerminate(_ note: Notification) { history.stop() }

    /// Opening the app again while it is running shows the window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow()
        return false
    }

    // MARK: On and off

    func setOn(_ on: Bool) {
        guard on != isOn else { return }
        isOn = on
        UserDefaults.standard.set(on, forKey: "alertsOn")
        NSLog("Alerts turned \(on ? "on" : "off")")
        tracker = ConnectionTracker() // start fresh; time spent off isn't an outage
        lastResponseMs = nil
        if !on { history.stop() }
        checkID += 1 // ignore any check still in flight
        timer?.invalidate()
        updateStatus()
        schedule(after: 0)
    }

    // MARK: Checking

    private func schedule(after seconds: TimeInterval) {
        guard isOn, !asleep else { return }
        timer?.invalidate()
        let t = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in self?.check() }
        t.tolerance = seconds * 0.2 // lets macOS group this with other wake-ups
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func check() {
        checkID += 1
        let id = checkID
        guard hasNetwork else { return finish(id, online: false, responseMs: nil) }
        nextProbe = 0
        probesRunning = 0
        askNextProbe(id)
    }

    private func askNextProbe(_ id: Int) {
        guard id == checkID, nextProbe < probes.count else { return }
        let url = probes[nextProbe], started = Date()
        nextProbe += 1
        probesRunning += 1
        session.dataTask(with: url) { _, response, _ in
            let ok = (response as? HTTPURLResponse).map { $0.statusCode < 400 } ?? false
            let ms = Date().timeIntervalSince(started) * 1000
            DispatchQueue.main.async {
                guard id == self.checkID else { return } // already answered
                self.probesRunning -= 1
                if ok { return self.finish(id, online: true, responseMs: ms) }
                self.askNextProbe(id)
                if self.probesRunning == 0 { self.finish(id, online: false, responseMs: nil) }
            }
        }.resume()
        if nextProbe < probes.count {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.askNextProbe(id) }
        }
    }

    private func finish(_ id: Int, online: Bool, responseMs: Double?) {
        guard id == checkID, isOn, !asleep else { return } // stale or already answered
        checkID += 1
        // A speed test fills the connection, so a slow or failed check then proves nothing.
        let testing = speedTest.phase != .idle
        if testing, !online { return schedule(after: 3) }
        let now = Date()
        if !testing { lastResponseMs = responseMs }
        history.recordCheck(at: now, responseMs: testing ? nil : responseMs)
        switch tracker.record(online: online, at: now) {
        case .wentDown:
            history.outageBegan(at: tracker.downSince ?? now, hadNetwork: hasNetwork)
            notify("Internet is down", hasNetwork ? "Connected to a network, but the internet isn't reachable." : "This Mac isn't connected to a network.")
        case .cameBack(let after):
            history.outageEnded(at: now)
            notify("Internet is back", "It was down for \(describe(duration: after)).")
        case nil: break
        }
        updateStatus()
        schedule(after: CheckSchedule.delay(state: tracker.state, lastCheckFailed: !online, hasNetwork: hasNetwork,
                                            downFor: tracker.downSince.map { now.timeIntervalSince($0) } ?? 0, power: powerSource))
    }

    private var powerSource: PowerSource {
        if ProcessInfo.processInfo.isLowPowerModeEnabled { return .lowPower }
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
        return source == kIOPSBatteryPowerValue ? .battery : .plugged
    }

    @objc private func willSleep() {
        asleep = true
        history.pause()
        timer?.invalidate()
        checkID += 1
    }

    @objc private func didWake() {
        asleep = false
        tracker.resetPendingFailures()
        schedule(after: 10) // give Wi-Fi time to reconnect
    }

    // MARK: Notifications

    func requestPermission() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, error in
            if let error { NSLog("Notification permission: \(error.localizedDescription)") }
            self.refreshPermission()
        }
    }

    func notify(_ title: String, _ body: String) {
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

    func refreshPermission() {
        UNUserNotificationCenter.current().getNotificationSettings { s in
            NSLog("Notification authorization status: \(s.authorizationStatus.rawValue)")
            DispatchQueue.main.async { self.model.notificationsBlocked = s.authorizationStatus == .denied }
        }
    }

    // MARK: Panel

    private func connectPanel() {
        model.setOn = { [weak self] in self?.setOn($0) }
        model.setOpensAtLogin = { [weak self] in self?.setOpensAtLogin($0) }
        model.sendTest = { [weak self] in self?.notify("Test alert", "Internet Notifier can reach you.") }
        model.openNotificationSettings = {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
        }
        model.showStats = { [weak self] in self?.showStats() }
        server.handler = { [weak self] in self?.answer($0, $1) }
        model.quit = { NSApp.terminate(nil) }

        popover.behavior = .transient
        popover.contentViewController = makePanel()
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover)
    }

    private func makePanel() -> NSViewController {
        let host = NSHostingController(rootView: PanelView(model: model))
        host.sizingOptions = .preferredContentSize
        return host
    }

    @objc func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown { return popover.performClose(nil) }
        refreshPermission()
        updateLoginState()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func updateStatus() {
        let symbol: String? // nil: the slashed globe
        let status: PanelModel.Status
        switch (isOn, tracker.state) {
        case (false, _): (symbol, status) = ("pause.circle", .off)
        case (true, .unknown): (symbol, status) = ("ellipsis.circle", .checking)
        case (true, .up): (symbol, status) = ("globe", .up)
        case (true, .down):
            let since = DateFormatter.localizedString(from: tracker.downSince ?? Date(), dateStyle: .none, timeStyle: .short)
            (symbol, status) = (nil, .down(since: since))
        }
        // Most checks change nothing, so skip redrawing the icon and panel.
        if statusItem.button?.image != nil, status == model.status, isOn == model.isOn { return }
        model.status = status
        model.isOn = isOn
        let label = "Internet Notifier: \(model.status.title)"
        let icon = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
            ?? slashedGlobe(pointSize: NSFont.systemFontSize, weight: .regular)
        icon.accessibilityDescription = label
        statusItem.button?.image = icon
        statusItem.button?.toolTip = label
    }

    private func updateLoginState() {
        model.opensAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: Stats page

    func showStats() {
        server.start { result in
            switch result {
            case .success(let url):
                self.popover.performClose(nil)
                self.openPage(url)
            case .failure(let error):
                NSApp.activate(ignoringOtherApps: true)
                NSAlert(error: error).runModal()
            }
        }
    }

    func openPage(_ url: URL) { NSWorkspace.shared.open(url) }

    private struct StatusReport: Encodable {
        var state: String
        var since, responseMs: Double?
        var network, speedError: String?
        var speedPhase: String
        var revision: Int
    }

    private func answer(_ method: String, _ path: String) -> StatsServer.Response? {
        switch (method, path) {
        case ("GET", "/"):
            guard let file = Bundle.main.url(forResource: "stats", withExtension: "html"), let page = try? Data(contentsOf: file) else { return nil }
            return .init(type: "text/html; charset=utf-8", body: page)
        case ("GET", "/api/status"):
            return json(StatusReport(state: stateName, since: tracker.state == .down ? tracker.downSince?.timeIntervalSince1970 : nil,
                                     responseMs: lastResponseMs, network: networkName, speedError: speedError,
                                     speedPhase: speedTest.phase.rawValue, revision: history.revision))
        case ("GET", "/api/history"):
            return json(history.data)
        case ("POST", "/api/speedtest"):
            runSpeedTest()
            return .init(status: "202 Accepted")
        default: return nil
        }
    }

    private var stateName: String {
        guard isOn else { return "off" }
        switch tracker.state {
        case .unknown: return "checking"
        case .up: return "up"
        case .down: return "down"
        }
    }

    private func json<T: Encodable>(_ value: T) -> StatsServer.Response {
        .init(body: (try? JSONEncoder().encode(value)) ?? Data("{}".utf8))
    }

    private func runSpeedTest() {
        guard speedTest.phase == .idle else { return }
        speedError = nil
        speedTest.run { result in
            switch result {
            case .success(let speed): self.history.recordSpeed(speed)
            case .failure(let error): self.speedError = error.localizedDescription
            }
        }
    }

    // MARK: Window

    @objc func showWindow() {
        if window == nil {
            let panel = makePanel()
            let w = NSWindow(contentViewController: panel)
            w.title = "Internet Notifier"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.setContentSize(panel.view.fittingSize)
            w.center()
            window = w
        }
        refreshPermission()
        updateLoginState()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func setOpensAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            NSAlert(error: error).runModal()
        }
        updateLoginState()
    }
}
