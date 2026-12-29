import Foundation

/// What the stats page shows. All times are seconds since 1970.
struct History: Codable, Equatable {
    /// A stretch of time during which the app was checking the connection.
    struct Span: Codable, Equatable { var start, end: Double }
    /// `end` is nil while the outage is ongoing. `recovered` is false if checking stopped before the internet returned.
    struct Outage: Codable, Equatable { var start: Double; var end: Double?; var recovered: Bool; var hadNetwork: Bool }
    /// Average response time over five minutes, or over an hour once it is two days old.
    struct Response: Codable, Equatable { var time, ms: Double; var count: Int }
    struct Speed: Codable, Equatable { var time, down, up, ping: Double }

    var monitored: [Span] = []
    var outages: [Outage] = []
    var responses: [Response] = []
    var speeds: [Speed] = []
}

/// Records history and keeps it in a JSON file on this Mac.
final class HistoryStore {
    private(set) var data = History()
    /// Changes when an outage or speed test is recorded, so the page knows to reload.
    private(set) var revision = 0

    private let file: URL
    private var continuesSpan = false
    private var lastSave = 0.0

    static let keepDays = 90.0
    private let maxGap = CheckSchedule.longest * 2 // allows for a late timer and a slow answer
    private let saveEvery = 600.0 // outages and speed tests are saved at once
    private let bucket = 300.0

    init(file: URL) {
        self.file = file
        guard let saved = try? Data(contentsOf: file) else { return }
        if let history = try? JSONDecoder().decode(History.self, from: saved) {
            data = history
            closeOpenOutage() // the app quit during an outage
        } else {
            // Keep an unreadable file instead of overwriting it.
            let backup = file.appendingPathExtension("unreadable")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.moveItem(at: file, to: backup)
        }
    }

    func recordCheck(at date: Date, responseMs: Double?) {
        let t = date.timeIntervalSince1970
        if continuesSpan, let last = data.monitored.last, t >= last.end, t - last.end <= maxGap {
            data.monitored[data.monitored.count - 1].end = t
        } else {
            data.monitored.append(.init(start: t, end: t))
        }
        continuesSpan = true

        if let ms = responseMs {
            let start = (t / bucket).rounded(.down) * bucket
            if let last = data.responses.last, last.time == start {
                let n = Double(last.count)
                data.responses[data.responses.count - 1] = .init(time: start, ms: (last.ms * n + ms) / (n + 1), count: last.count + 1)
            } else {
                data.responses.append(.init(time: start, ms: ms, count: 1))
            }
        }
        if t - lastSave >= saveEvery { save(now: t) }
    }

    func outageBegan(at date: Date, hadNetwork: Bool) {
        data.outages.append(.init(start: date.timeIntervalSince1970, end: nil, recovered: false, hadNetwork: hadNetwork))
        changed()
    }

    func outageEnded(at date: Date) {
        guard let last = data.outages.last, last.end == nil else { return }
        data.outages[data.outages.count - 1].end = date.timeIntervalSince1970
        data.outages[data.outages.count - 1].recovered = true
        changed()
    }

    func recordSpeed(_ speed: History.Speed) {
        data.speeds.append(speed)
        changed()
    }

    /// The Mac is going to sleep: the time until the next check wasn't watched.
    func pause() {
        continuesSpan = false
        save(now: Date().timeIntervalSince1970)
    }

    /// Alerts were turned off or the app is quitting.
    func stop() {
        closeOpenOutage()
        continuesSpan = false
        changed()
    }

    private func closeOpenOutage() {
        guard let last = data.outages.last, last.end == nil else { return }
        data.outages[data.outages.count - 1].end = max(last.start, data.monitored.last?.end ?? last.start)
    }

    /// Merges older five-minute averages into hourly ones, which keeps the file small.
    static func condensed(_ responses: [History.Response], before cutoff: Double) -> [History.Response] {
        var result: [History.Response] = []
        for r in responses {
            let hour = (r.time / 3600).rounded(.down) * 3600
            if hour + 3600 <= cutoff, let last = result.last, last.time >= hour {
                let total = last.count + r.count
                let ms = (last.ms * Double(last.count) + r.ms * Double(r.count)) / Double(total)
                result[result.count - 1] = .init(time: last.time, ms: ms, count: total)
            } else {
                result.append(r)
            }
        }
        return result
    }

    private func changed() {
        revision += 1
        save(now: Date().timeIntervalSince1970)
    }

    private func save(now: Double) {
        lastSave = now
        let oldest = now - Self.keepDays * 86400
        data.monitored.removeAll { $0.end < oldest }
        data.outages.removeAll { ($0.end ?? now) < oldest }
        data.responses.removeAll { $0.time < oldest }
        data.speeds.removeAll { $0.time < oldest }
        data.responses = Self.condensed(data.responses, before: now - 2 * 86400)
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(data).write(to: file, options: .atomic)
        } catch {
            NSLog("Couldn't save history: \(error.localizedDescription)")
        }
    }
}
