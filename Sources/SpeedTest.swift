import Foundation

/// Measures ping, download and upload against Cloudflare's public speed test server.
/// Uses at most about 40 MB per run. Call it from the main thread.
final class SpeedTest: NSObject, URLSessionDataDelegate {
    enum Phase: String { case idle, ping, download, upload }
    struct Failure: LocalizedError { let errorDescription: String? }

    private(set) var phase = Phase.idle
    private let server = "https://speed.cloudflare.com"
    private let timeLimit = 8.0

    private var session: URLSession!
    private var tasks: [URLSessionTask] = []
    private var pending = 0
    private var bytes = 0
    private var startedAt: Date?
    private var limit: Timer?
    private var transferDone: ((Result<Double, Error>) -> Void)?

    override init() {
        super.init()
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 10
        c.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        session = URLSession(configuration: c, delegate: self, delegateQueue: .main)
    }

    func run(done: @escaping (Result<History.Speed, Error>) -> Void) {
        guard phase == .idle else { return }
        let finish: (Result<History.Speed, Error>) -> Void = { self.phase = .idle; done($0) }
        phase = .ping
        ping(times: []) { ping in
            guard case .success(let ms) = ping else { return finish(ping.map { _ in fatalError() }) }
            self.phase = .download
            let get = URLRequest(url: URL(string: "\(self.server)/__down?bytes=10000000")!)
            self.transfer((0..<3).map { _ in self.session.dataTask(with: get) }) { down in
                guard case .success(let downMbps) = down else { return finish(down.map { _ in fatalError() }) }
                self.phase = .upload
                var post = URLRequest(url: URL(string: "\(self.server)/__up")!)
                post.httpMethod = "POST"
                post.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
                // Random bytes, so nothing on the way can compress them.
                let body = Data((0..<625_000).flatMap { _ in withUnsafeBytes(of: UInt64.random(in: 0 ... .max), Array.init) })
                self.transfer((0..<2).map { _ in self.session.uploadTask(with: post, from: body) }) { up in
                    finish(up.map { .init(time: Date().timeIntervalSince1970, down: downMbps, up: $0, ping: ms) })
                }
            }
        }
    }

    /// The median of five tiny requests, after one that only opens the connection.
    private func ping(times: [Double], done: @escaping (Result<Double, Error>) -> Void) {
        if times.count == 6 { return done(.success(times.dropFirst().sorted()[2])) }
        let start = Date()
        session.dataTask(with: URL(string: "\(server)/__down?bytes=0")!) { _, response, error in
            if let error { return done(.failure(error)) }
            if let problem = self.problem(response) { return done(.failure(problem)) }
            self.ping(times: times + [Date().timeIntervalSince(start) * 1000], done: done)
        }.resume()
    }

    private func problem(_ response: URLResponse?) -> Failure? {
        guard let code = (response as? HTTPURLResponse)?.statusCode, code >= 400 else { return nil }
        return Failure(errorDescription: code == 429
            ? "The speed test server is limiting requests. Try again in a few minutes."
            : "The speed test server returned an error (\(code)).")
    }

    /// Runs the tasks together until they finish or time runs out, then reports megabits per second.
    private func transfer(_ newTasks: [URLSessionTask], done: @escaping (Result<Double, Error>) -> Void) {
        tasks = newTasks
        pending = newTasks.count
        bytes = 0
        startedAt = nil
        transferDone = done
        limit = Timer.scheduledTimer(withTimeInterval: timeLimit, repeats: false) { [weak self] _ in self?.endTransfer(nil) }
        newTasks.forEach { $0.resume() }
    }

    private func endTransfer(_ error: Error?) {
        guard let done = transferDone else { return }
        transferDone = nil
        limit?.invalidate()
        let seconds = startedAt.map { Date().timeIntervalSince($0) } ?? 0
        tasks.forEach { $0.cancel() }
        tasks = []
        if let error { return done(.failure(error)) }
        guard bytes > 0, seconds > 0 else {
            return done(.failure(Failure(errorDescription: "The speed test server didn't respond in time.")))
        }
        done(.success(Double(bytes) * 8 / seconds / 1_000_000))
    }

    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if tasks.contains(dataTask), let problem = problem(response) { endTransfer(problem) }
        if startedAt == nil, phase == .download { startedAt = Date() }
        completionHandler(.allow)
    }

    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if phase == .download, tasks.contains(dataTask) { bytes += data.count }
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, didSendBodyData sent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard phase == .upload, tasks.contains(task) else { return }
        // The first chunk only fills local buffers, so start timing from there without counting it.
        if startedAt == nil { startedAt = Date() } else { bytes += Int(sent) }
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard tasks.contains(task) else { return }
        if let error { return endTransfer(error) }
        pending -= 1
        if pending == 0 { endTransfer(nil) }
    }
}
