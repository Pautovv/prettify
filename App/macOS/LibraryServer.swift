import Foundation
import Network
import Combine

final class LibraryServer: ObservableObject {
    enum Status: Equatable {
        case stopped
        case starting
        case ready(port: UInt16)
        case failed(String)
    }

    @Published private(set) var status: Status = .stopped
    @Published private(set) var userState: UserLibraryState

    private let queue = DispatchQueue(label: "dev.prettify.library-server", qos: .userInitiated)
    private let lock = NSLock()
    private var listener: NWListener?
    private var library: IndexedLibrary = .empty
    private var storedState: UserLibraryState
    private var checksumCache: [URL: (size: Int64, modified: Date, checksum: AudioChecksum)] = [:]

    init() {
        let state = Self.loadState()
        self.storedState = state
        self.userState = state
    }

    deinit {
        listener?.cancel()
    }

    func start() {
        guard listener == nil else { return }
        status = .starting
        do {
            let listener = try NWListener(using: .tcp, on: .any)
            listener.service = NWListener.Service(name: "prettify Mac", type: "_prettify._tcp")
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                DispatchQueue.main.async {
                    switch state {
                    case .ready:
                        self.status = .ready(port: listener.port?.rawValue ?? 0)
                    case .failed(let error):
                        self.status = .failed(error.localizedDescription)
                    case .cancelled:
                        self.status = .stopped
                    default:
                        break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            self.listener = listener
            listener.start(queue: queue)
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        status = .stopped
    }

    func update(library: IndexedLibrary) {
        lock.lock()
        self.library = library
        lock.unlock()
    }

    func replaceUserState(_ state: UserLibraryState) {
        lock.lock()
        storedState = state
        lock.unlock()
        Self.saveState(state)
        if Thread.isMainThread {
            userState = state
        } else {
            DispatchQueue.main.async { [weak self] in self?.userState = state }
        }
    }

    private func snapshot() -> IndexedLibrary {
        lock.lock()
        defer { lock.unlock() }
        return library
    }

    private func stateSnapshot() -> UserLibraryState {
        lock.lock()
        defer { lock.unlock() }
        return storedState
    }

    var latestUserState: UserLibraryState { stateSnapshot() }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(on: connection, accumulated: Data())
    }

    private func receive(on connection: NWConnection, accumulated: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 128 * 1_024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = accumulated
            if let data { buffer.append(data) }

            if let request = HTTPRequest.parseIfComplete(buffer) {
                self.route(request, connection: connection)
            } else if isComplete || error != nil || buffer.count > 32 * 1_024 * 1_024 {
                self.send(status: 400, contentType: "text/plain; charset=utf-8", body: Data("Bad Request".utf8), on: connection)
            } else {
                self.receive(on: connection, accumulated: buffer)
            }
        }
    }

    private func route(_ request: HTTPRequest, connection: NWConnection) {
        let parts = request.path.split(separator: "/").map(String.init)

        if request.method == "GET", request.path == "/v1/health" {
            let body = Data("{\"status\":\"ok\"}".utf8)
            send(status: 200, contentType: "application/json", body: body, on: connection)
            return
        }

        if request.method == "GET", request.path == "/v1/catalog" {
            sendJSON(snapshot().catalog, on: connection)
            return
        }

        if request.method == "GET", request.path == "/v1/revision" {
            let library = snapshot()
            let state = stateSnapshot()
            sendJSON(
                LibrarySyncStatus(
                    catalogRevision: library.catalog.revision,
                    stateRevision: state.revision,
                    generatedAt: library.catalog.generatedAt
                ),
                on: connection
            )
            return
        }

        if request.method == "GET", request.path == "/v1/diagnostics" {
            sendJSON(snapshot().issues, on: connection)
            return
        }

        if request.method == "GET", request.path == "/v1/state" {
            sendJSON(stateSnapshot(), on: connection)
            return
        }

        if request.method == "PUT", request.path == "/v1/state" {
            do {
                let state = try JSONDecoder.prettify.decode(UserLibraryState.self, from: request.body)
                let current = stateSnapshot()
                guard state.revision > current.revision || state == current else {
                    send(status: 409, contentType: "application/json", body: Data("{\"error\":\"state_conflict\"}".utf8), on: connection)
                    return
                }
                var merged = UserLibraryState.merge(current, state)
                if merged != state {
                    merged.revision = max(current.revision, state.revision)
                    merged.touch()
                }
                replaceUserState(merged)
                send(status: 204, contentType: "application/json", body: Data(), on: connection)
            } catch {
                send(status: 422, contentType: "text/plain; charset=utf-8", body: Data(error.localizedDescription.utf8), on: connection)
            }
            return
        }

        if request.method == "GET", parts.count == 3, parts[0] == "v1", parts[1] == "artwork" {
            guard let data = snapshot().artwork(for: parts[2]) else {
                send(status: 404, contentType: "text/plain", body: Data(), on: connection)
                return
            }
            send(status: 200, contentType: "image/jpeg", body: data, on: connection, cache: true)
            return
        }

        if request.method == "GET", parts.count == 3, parts[0] == "v1", parts[1] == "artist-artwork" {
            guard let data = snapshot().artistArtwork(for: parts[2]) else {
                send(status: 404, contentType: "text/plain", body: Data(), on: connection)
                return
            }
            send(status: 200, contentType: "image/jpeg", body: data, on: connection, cache: true)
            return
        }

        if request.method == "GET", parts.count == 3, parts[0] == "v1", parts[1] == "artist-about-artwork" {
            guard let data = snapshot().artistAboutArtwork(for: parts[2]) else {
                send(status: 404, contentType: "text/plain", body: Data(), on: connection)
                return
            }
            send(status: 200, contentType: "image/jpeg", body: data, on: connection, cache: true)
            return
        }

        if request.method == "GET", parts.count == 3, parts[0] == "v1", parts[1] == "lyrics" {
            sendJSON(snapshot().lyrics(for: parts[2]), on: connection)
            return
        }

        if request.method == "GET", parts.count == 3, parts[0] == "v1", parts[1] == "audio" {
            guard let url = snapshot().fileURL(for: parts[2]) else {
                send(status: 404, contentType: "text/plain", body: Data(), on: connection)
                return
            }
            sendFile(url, rangeHeader: request.headers["range"], on: connection)
            return
        }

        if request.method == "GET", parts.count == 3, parts[0] == "v1", parts[1] == "audio-checksum" {
            guard let url = snapshot().fileURL(for: parts[2]) else {
                send(status: 404, contentType: "text/plain", body: Data(), on: connection)
                return
            }
            DispatchQueue.global(qos: .utility).async { [weak self] in
                guard let self else { return }
                do {
                    self.sendJSON(try self.cachedChecksum(for: url), on: connection)
                } catch {
                    self.send(status: 500, contentType: "text/plain", body: Data(error.localizedDescription.utf8), on: connection)
                }
            }
            return
        }

        send(status: 404, contentType: "application/json", body: Data("{\"error\":\"not_found\"}".utf8), on: connection)
    }

    private func sendJSON<T: Encodable>(_ value: T, on connection: NWConnection) {
        do {
            let body = try JSONEncoder.prettify.encode(value)
            send(status: 200, contentType: "application/json", body: body, on: connection)
        } catch {
            send(status: 500, contentType: "text/plain", body: Data(error.localizedDescription.utf8), on: connection)
        }
    }

    private func send(
        status: Int,
        contentType: String,
        body: Data,
        on connection: NWConnection,
        cache: Bool = false
    ) {
        let header = responseHeader(
            status: status,
            contentType: contentType,
            contentLength: UInt64(body.count),
            extra: cache ? ["Cache-Control": "public, max-age=31536000"] : [:]
        )
        var payload = header
        payload.append(body)
        connection.send(content: payload, completion: .contentProcessed { _ in connection.cancel() })
    }

    private func cachedChecksum(for url: URL) throws -> AudioChecksum {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let size = Int64(values.fileSize ?? 0)
        let modified = values.contentModificationDate ?? .distantPast
        lock.lock()
        let cached = checksumCache[url]
        lock.unlock()
        if let cached, cached.size == size, cached.modified == modified { return cached.checksum }

        let checksum = try AudioIntegrity.checksum(for: url)
        lock.lock()
        if checksumCache.count >= 2_048 { checksumCache.removeAll(keepingCapacity: true) }
        checksumCache[url] = (size, modified, checksum)
        lock.unlock()
        return checksum
    }

    private func sendFile(_ url: URL, rangeHeader: String?, on connection: NWConnection) {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            let total = (attributes[.size] as? NSNumber)?.uint64Value ?? 0
            let requestedStart = rangeHeader.flatMap(parseRangeStart) ?? 0
            let start = min(requestedStart, total)
            let length = total - start
            var extra = ["Accept-Ranges": "bytes"]
            let status = start > 0 ? 206 : 200
            if status == 206 { extra["Content-Range"] = "bytes \(start)-\(max(start, total) - 1)/\(total)" }
            let header = responseHeader(
                status: status,
                contentType: AudioFileSupport.contentType(for: url),
                contentLength: length,
                extra: extra
            )
            let handle = try FileHandle(forReadingFrom: url)
            try handle.seek(toOffset: start)
            connection.send(content: header, completion: .contentProcessed { [weak self] error in
                guard error == nil else {
                    try? handle.close()
                    connection.cancel()
                    return
                }
                self?.sendNextChunk(handle: handle, remaining: length, on: connection)
            })
        } catch {
            send(status: 500, contentType: "text/plain", body: Data(error.localizedDescription.utf8), on: connection)
        }
    }

    private func sendNextChunk(handle: FileHandle, remaining: UInt64, on connection: NWConnection) {
        guard remaining > 0 else {
            try? handle.close()
            connection.cancel()
            return
        }
        do {
            let count = min(Int(remaining), 512 * 1_024)
            guard let data = try handle.read(upToCount: count), !data.isEmpty else {
                try? handle.close()
                connection.cancel()
                return
            }
            connection.send(content: data, completion: .contentProcessed { [weak self] error in
                guard error == nil else {
                    try? handle.close()
                    connection.cancel()
                    return
                }
                self?.sendNextChunk(handle: handle, remaining: remaining - UInt64(data.count), on: connection)
            })
        } catch {
            try? handle.close()
            connection.cancel()
        }
    }

    private func responseHeader(
        status: Int,
        contentType: String,
        contentLength: UInt64,
        extra: [String: String]
    ) -> Data {
        let reason: String
        switch status {
        case 200: reason = "OK"
        case 204: reason = "No Content"
        case 206: reason = "Partial Content"
        case 400: reason = "Bad Request"
        case 409: reason = "Conflict"
        case 404: reason = "Not Found"
        case 422: reason = "Unprocessable Content"
        default: reason = "Internal Server Error"
        }
        var lines = [
            "HTTP/1.1 \(status) \(reason)",
            "Content-Type: \(contentType)",
            "Content-Length: \(contentLength)",
            "Connection: close",
            "Server: prettify/0.1"
        ]
        lines.append(contentsOf: extra.map { "\($0.key): \($0.value)" })
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
    }

    private func parseRangeStart(_ header: String) -> UInt64? {
        guard header.hasPrefix("bytes=") else { return nil }
        return UInt64(header.dropFirst(6).split(separator: "-", maxSplits: 1).first ?? "")
    }

    private static var stateURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("prettify", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("user-state.json")
    }

    private static func loadState() -> UserLibraryState {
        guard let data = try? Data(contentsOf: stateURL),
              let state = try? JSONDecoder.prettify.decode(UserLibraryState.self, from: data) else {
            return .initial
        }
        return state
    }

    private static func saveState(_ state: UserLibraryState) {
        guard let data = try? JSONEncoder.prettify.encode(state) else { return }
        try? data.write(to: stateURL, options: .atomic)
    }
}

private struct HTTPRequest {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data

    static func parseIfComplete(_ data: Data) -> HTTPRequest? {
        let marker = Data("\r\n\r\n".utf8)
        guard let headerRange = data.range(of: marker),
              let headerText = String(data: data[..<headerRange.lowerBound], encoding: .utf8) else {
            return nil
        }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let requestParts = requestLine.split(separator: " ")
        guard requestParts.count >= 2 else { return nil }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }

        let bodyStart = headerRange.upperBound
        let expectedLength = Int(headers["content-length"] ?? "0") ?? 0
        guard data.count - bodyStart >= expectedLength else { return nil }
        let body = data.subdata(in: bodyStart..<(bodyStart + expectedLength))
        let rawPath = String(requestParts[1]).split(separator: "?", maxSplits: 1).first.map(String.init) ?? "/"
        return HTTPRequest(
            method: String(requestParts[0]).uppercased(),
            path: rawPath.removingPercentEncoding ?? rawPath,
            headers: headers,
            body: body
        )
    }
}
