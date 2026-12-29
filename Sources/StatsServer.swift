import Foundation
import Network

/// Serves the stats page to browsers on this Mac only.
final class StatsServer {
    struct Response { var status = "200 OK"; var type = "application/json"; var body = Data() }

    /// Answers a method and path, e.g. ("GET", "/api/status"). Return nil for "not found".
    var handler: (_ method: String, _ path: String) -> Response? = { _, _ in nil }

    private var listener: NWListener?
    private let preferredPort: NWEndpoint.Port = 47615

    /// Calls back with the page's address once the server is ready.
    func start(done: @escaping (Result<URL, Error>) -> Void) {
        if let port = listener?.port, listener?.state == .ready { return done(.success(address(port))) }
        listener?.cancel()
        listen(on: preferredPort) { result in
            if case .failure = result { return self.listen(on: .any, done: done) } // port taken
            done(result)
        }
    }

    private func address(_ port: NWEndpoint.Port) -> URL { URL(string: "http://127.0.0.1:\(port.rawValue)/")! }

    private func listen(on port: NWEndpoint.Port, done: @escaping (Result<URL, Error>) -> Void) {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)
        parameters.allowLocalEndpointReuse = true
        do {
            let l = try NWListener(using: parameters)
            var answered = false
            l.newConnectionHandler = { [weak self] in self?.accept($0) }
            l.stateUpdateHandler = { [weak self, weak l] state in
                guard let self, let l, !answered else { return }
                switch state {
                case .ready:
                    answered = true
                    done(.success(self.address(l.port!)))
                case .failed(let error), .waiting(let error):
                    answered = true
                    l.cancel()
                    done(.failure(error))
                default: break
                }
            }
            listener = l
            l.start(queue: .main)
        } catch { done(.failure(error)) }
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { connection.cancel() }
        read(connection, Data())
    }

    private func read(_ connection: NWConnection, _ soFar: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, ended, error in
            guard let self else { return connection.cancel() }
            let all = soFar + (data ?? Data())
            if let end = all.range(of: Data("\r\n\r\n".utf8)) {
                self.send(self.answer(String(decoding: all[..<end.lowerBound], as: UTF8.self)), on: connection)
            } else if ended || error != nil || all.count > 16384 {
                connection.cancel()
            } else {
                self.read(connection, all)
            }
        }
    }

    private func answer(_ head: String) -> Response {
        let lines = head.components(separatedBy: "\r\n")
        let request = lines[0].split(separator: " ")
        guard request.count == 3 else { return Response(status: "400 Bad Request") }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        // Other websites must not be able to read this page or start speed tests:
        // the Host check stops DNS tricks, and browsers won't send the custom header across sites.
        guard let port = listener?.port?.rawValue, headers["host"] == "127.0.0.1:\(port)" else { return Response(status: "403 Forbidden") }
        let method = String(request[0])
        if method != "GET", headers["x-internet-notifier"] == nil { return Response(status: "403 Forbidden") }
        return handler(method, String(request[1])) ?? Response(status: "404 Not Found")
    }

    private func send(_ r: Response, on connection: NWConnection) {
        let head = """
        HTTP/1.1 \(r.status)\r
        Content-Type: \(r.type)\r
        Content-Length: \(r.body.count)\r
        Cache-Control: no-store\r
        X-Content-Type-Options: nosniff\r
        Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'\r
        Connection: close\r
        \r

        """
        connection.send(content: Data(head.utf8) + r.body, completion: .contentProcessed { _ in connection.cancel() })
    }
}
