import Foundation
import Network

final class MJPEGServer {
    private let queue = DispatchQueue(label: "TeslaScreenMirror.MJPEGServer", qos: .userInitiated)
    private let port: NWEndpoint.Port
    private var listener: NWListener?
    private var streamClients: [UUID: StreamClient] = [:]

    init(port: UInt16) {
        self.port = NWEndpoint.Port(rawValue: port)!
    }

    func start() throws {
        let listener = try NWListener(using: .tcp, on: port)
        listener.service = NWListener.Service(name: "Tesla Screen Mirror", type: "_teslamirror._tcp")
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        listener.stateUpdateHandler = { state in
            if case .failed(let error) = state {
                NSLog("TeslaScreenMirror listener failed: %@", error.localizedDescription)
            }
        }
        self.listener = listener
        listener.start(queue: queue)
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.listener?.cancel()
            self.listener = nil
            self.streamClients.values.forEach { $0.cancel() }
            self.streamClients.removeAll()
        }
    }

    func broadcast(jpeg: Data) {
        queue.async { [weak self] in
            self?.streamClients.values.forEach { $0.offer(jpeg) }
        }
    }

    private func accept(_ connection: NWConnection) {
        connection.stateUpdateHandler = { state in
            if case .failed(let error) = state {
                NSLog("TeslaScreenMirror connection failed: %@", error.localizedDescription)
            }
        }
        connection.start(queue: queue)
        receiveRequest(connection, accumulated: Data())
    }

    private func receiveRequest(_ connection: NWConnection, accumulated: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8_192) { [weak self] data, _, complete, error in
            guard let self else { return }
            var request = accumulated
            if let data { request.append(data) }

            if request.count > 16_384 {
                self.sendSimple(connection, status: "413 Payload Too Large", contentType: "text/plain", body: Data("Request too large".utf8))
                return
            }

            if request.range(of: Data("\r\n\r\n".utf8)) != nil || complete {
                self.route(connection, request: request)
            } else if error == nil {
                self.receiveRequest(connection, accumulated: request)
            } else {
                connection.cancel()
            }
        }
    }

    private func route(_ connection: NWConnection, request: Data) {
        guard let text = String(data: request, encoding: .utf8),
              let firstLine = text.components(separatedBy: "\r\n").first else {
            sendSimple(connection, status: "400 Bad Request", contentType: "text/plain", body: Data("Bad request".utf8))
            return
        }

        let path = firstLine.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
        switch path.split(separator: "?").first.map(String.init) ?? path {
        case "/":
            sendSimple(connection, status: "200 OK", contentType: "text/html; charset=utf-8", body: Data(Self.viewerHTML.utf8))
        case "/status", "/health":
            let body = Data("{\"ok\":true,\"stream\":\"mjpeg\",\"audio\":false}".utf8)
            sendSimple(connection, status: "200 OK", contentType: "application/json", body: body)
        case "/stream.mjpg":
            let id = UUID()
            let client = StreamClient(id: id, connection: connection, queue: queue) { [weak self] id in
                self?.streamClients.removeValue(forKey: id)
            }
            streamClients[id] = client
            client.start()
        default:
            sendSimple(connection, status: "404 Not Found", contentType: "text/plain", body: Data("Not found".utf8))
        }
    }

    private func sendSimple(_ connection: NWConnection, status: String, contentType: String, body: Data) {
        let header = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        var response = Data(header.utf8)
        response.append(body)
        connection.send(content: response, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private static let viewerHTML = #"""
<!doctype html>
<html lang="nl">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1">
<title>Tesla Screen Mirror</title>
<style>
html,body{margin:0;width:100%;height:100%;background:#050505;color:#fff;font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif;overflow:hidden}
main{width:100%;height:100%;display:flex;align-items:center;justify-content:center}
img{display:block;max-width:100%;max-height:100%;object-fit:contain}
#status{position:fixed;left:18px;top:16px;background:rgba(0,0,0,.68);padding:10px 14px;border-radius:20px;font-size:15px}
#bar{position:fixed;right:18px;top:14px;display:flex;gap:8px}
button{font-size:16px;color:#fff;background:#c22;border:0;border-radius:12px;padding:11px 16px}
#notice{position:fixed;left:0;right:0;bottom:10px;text-align:center;color:#bbb;font-size:13px}
</style>
</head>
<body>
<main><img id="screen" src="/stream.mjpg" alt="iPhone-scherm"></main>
<div id="status">Verbinden…</div>
<div id="bar"><button id="retry">Opnieuw verbinden</button><button id="full">Fullscreen</button></div>
<div id="notice">Video alleen gebruiken wanneer het voertuig veilig geparkeerd staat. Eerste versie: geen audio.</div>
<script>
const image=document.getElementById('screen');const status=document.getElementById('status');
image.onload=()=>status.textContent='Verbonden';image.onerror=()=>{status.textContent='Wachten op iPhone';setTimeout(()=>image.src='/stream.mjpg?t='+Date.now(),2000)};
document.getElementById('retry').onclick=()=>image.src='/stream.mjpg?t='+Date.now();
document.getElementById('full').onclick=()=>document.documentElement.requestFullscreen?.();
</script>
</body>
</html>
"""#
}

private final class StreamClient {
    let id: UUID
    private let connection: NWConnection
    private let queue: DispatchQueue
    private let onClose: (UUID) -> Void
    private var sending = false
    private var latestJPEG: Data?
    private var closed = false

    init(id: UUID, connection: NWConnection, queue: DispatchQueue, onClose: @escaping (UUID) -> Void) {
        self.id = id
        self.connection = connection
        self.queue = queue
        self.onClose = onClose
    }

    func start() {
        let header = "HTTP/1.1 200 OK\r\nContent-Type: multipart/x-mixed-replace; boundary=frame\r\nCache-Control: no-store, no-cache, must-revalidate\r\nPragma: no-cache\r\nConnection: keep-alive\r\n\r\n"
        connection.send(content: Data(header.utf8), completion: .contentProcessed { [weak self] error in
            self?.queue.async {
                if error != nil { self?.finish() }
            }
        })
    }

    func offer(_ jpeg: Data) {
        guard !closed else { return }
        if sending {
            latestJPEG = jpeg
            return
        }
        send(jpeg)
    }

    func cancel() {
        finish()
    }

    private func send(_ jpeg: Data) {
        sending = true
        var chunk = Data("--frame\r\nContent-Type: image/jpeg\r\nContent-Length: \(jpeg.count)\r\n\r\n".utf8)
        chunk.append(jpeg)
        chunk.append(Data("\r\n".utf8))
        connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            self.queue.async {
                if error != nil {
                    self.finish()
                    return
                }
                self.sending = false
                if let latest = self.latestJPEG {
                    self.latestJPEG = nil
                    self.send(latest)
                }
            }
        })
    }

    private func finish() {
        guard !closed else { return }
        closed = true
        latestJPEG = nil
        connection.cancel()
        onClose(id)
    }
}

