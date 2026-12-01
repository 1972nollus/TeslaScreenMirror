import Foundation
import Network

final class MJPEGServer {
    private let queue = DispatchQueue(label: "TeslaScreenMirror.MJPEGServer", qos: .userInitiated)
    private let port: NWEndpoint.Port
    private var listener: NWListener?
    private var streamClients: [UUID: StreamClient] = [:]
    private var audioClients: [UUID: AudioClient] = [:]
    private var recentAudioPackets: [Data] = []
    private var audioSequence = 0
    private var lastAudioInput: TimeInterval?
    private var lastAudibleAudio: TimeInterval?
    private var lastAudioInputWasReadable = false

    init(port: UInt16) {
        self.port = NWEndpoint.Port(rawValue: port)!
    }

    func start(onFailure: ((NWError) -> Void)? = nil) throws {
        let listener = try NWListener(using: .tcp, on: port)
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        listener.stateUpdateHandler = { state in
            if case .failed(let error) = state {
                NSLog("TeslaScreenMirror listener failed: %@", error.localizedDescription)
                onFailure?(error)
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
            self.audioClients.values.forEach { $0.cancel() }
            self.audioClients.removeAll()
            self.recentAudioPackets.removeAll()
            self.audioSequence = 0
            self.lastAudioInput = nil
            self.lastAudibleAudio = nil
            self.lastAudioInputWasReadable = false
        }
    }

    func broadcast(jpeg: Data) {
        queue.async { [weak self] in
            self?.streamClients.values.forEach { $0.offer(jpeg) }
        }
    }

    func broadcast(audioPacket: AudioEncoder.Packet?) {
        queue.async { [weak self] in
            guard let self else { return }
            let now = ProcessInfo.processInfo.systemUptime
            self.lastAudioInput = now
            self.lastAudioInputWasReadable = audioPacket != nil
            guard let audioPacket else { return }
            if audioPacket.containsSound {
                self.lastAudibleAudio = now
            }
            self.recentAudioPackets.append(audioPacket.data)
            self.audioSequence += 1
            if self.recentAudioPackets.count > 24 {
                self.recentAudioPackets.removeFirst()
            }
            self.audioClients.values.forEach { $0.offer(audioPacket.data) }
        }
    }

    private var audioState: String {
        let now = ProcessInfo.processInfo.systemUptime
        guard let lastAudioInput, now - lastAudioInput < 2 else { return "no-input" }
        guard lastAudioInputWasReadable else { return "unsupported" }
        guard let lastAudibleAudio, now - lastAudibleAudio < 2 else { return "silent" }
        return "playing"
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
            let body = Data("{\"ok\":true,\"stream\":\"mjpeg\",\"audio\":true}".utf8)
            sendSimple(connection, status: "200 OK", contentType: "application/json", body: body)
        case "/stream.mjpg":
            let id = UUID()
            let client = StreamClient(id: id, connection: connection, queue: queue) { [weak self] id in
                self?.streamClients.removeValue(forKey: id)
            }
            streamClients[id] = client
            client.start()
        case "/audio-batch.pcm":
            let cursorValue = URLComponents(string: path)?.queryItems?
                .first { $0.name == "after" }?.value
            let cursor = cursorValue.flatMap { Int($0) } ?? audioSequence
            let oldestCursor = audioSequence - recentAudioPackets.count
            let validCursor = min(audioSequence, max(oldestCursor, cursor))
            var batch = Data()
            for packet in recentAudioPackets.dropFirst(validCursor - oldestCursor) {
                batch.append(packet)
            }
            sendSimple(
                connection,
                status: "200 OK",
                contentType: "application/octet-stream",
                body: batch,
                extraHeaders: "X-Audio-Sequence: \(audioSequence)\r\nX-Audio-State: \(audioState)\r\n"
            )
        case "/audio.pcm":
            let id = UUID()
            let client = AudioClient(id: id, connection: connection, queue: queue) { [weak self] id in
                self?.audioClients.removeValue(forKey: id)
            }
            audioClients[id] = client
            client.start()
        default:
            sendSimple(connection, status: "404 Not Found", contentType: "text/plain", body: Data("Not found".utf8))
        }
    }

    private func sendSimple(
        _ connection: NWConnection,
        status: String,
        contentType: String,
        body: Data,
        extraHeaders: String = ""
    ) {
        let header = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\n\(extraHeaders)Connection: close\r\n\r\n"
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
button{min-height:44px;font-size:16px;color:#fff;background:#c22;border:0;border-radius:12px;padding:11px 16px;touch-action:manipulation}
#audioStatus:not([hidden]){display:block;max-width:180px;margin-top:4px}
</style>
</head>
<body>
<main><img id="screen" src="/stream.mjpg" alt="iPhone-scherm"></main>
<div id="status"><span id="videoStatus">Verbinden…</span><span id="audioStatus" role="status" hidden></span></div>
<div id="bar"><button id="audio">Start geluid</button><button id="retry">Opnieuw verbinden</button><button id="full">Fullscreen</button></div>
<script>
const image=document.getElementById('screen');const status=document.getElementById('videoStatus');
image.onload=()=>status.textContent='Verbonden';image.onerror=()=>{status.textContent='Wachten op iPhone';setTimeout(()=>image.src='/stream.mjpg?t='+Date.now(),2000)};
document.getElementById('retry').onclick=()=>image.src='/stream.mjpg?t='+Date.now();
document.getElementById('full').onclick=async()=>{
  const root=document.documentElement;
  const enterFullscreen=root.requestFullscreen||root.webkitRequestFullscreen;
  if(!enterFullscreen){status.textContent='Fullscreen niet beschikbaar';return}
  try{await enterFullscreen.call(root)}catch(error){status.textContent='Fullscreen niet beschikbaar'}
};
const audioButton=document.getElementById('audio');
const audioStatus=document.getElementById('audioStatus');
let audioSession=null;

function showAudioStatus(message){
  audioStatus.textContent=message;
  audioStatus.hidden=!message;
}

function stopAudio(session){
  if(audioSession!==session)return;
  audioSession=null;
  session.controller.abort();
  if(session.context)session.context.close().catch(()=>{});
  audioButton.textContent='Start geluid';
}

audioButton.onclick=async()=>{
  if(audioSession){
    stopAudio(audioSession);
    showAudioStatus('');
    return;
  }

  const session={controller:new AbortController(),context:null};
  audioSession=session;
  audioButton.textContent='Stop geluid';
  showAudioStatus('Wachten op app-geluid…');
  try{
    const AudioEngine=window.AudioContext||window.webkitAudioContext;
    if(!AudioEngine)throw new Error('Deze browser ondersteunt geen Web Audio.');
    const context=new AudioEngine();
    session.context=context;
    await context.resume();

    let cursor=null;
    let nextTime=context.currentTime;
    while(!session.controller.signal.aborted){
      const path=cursor===null?'/audio-batch.pcm':'/audio-batch.pcm?after='+cursor;
      const response=await fetch(path,{signal:session.controller.signal,cache:'no-store'});
      const sequence=response.headers.get('X-Audio-Sequence');
      if(!response.ok||sequence===null)throw new Error('Geen audioverbinding met de iPhone.');
      const bytes=new DataView(await response.arrayBuffer());
      if(session.controller.signal.aborted)return;
      cursor=sequence;

      if(bytes.byteLength){
        if(nextTime<context.currentTime+.04||nextTime>context.currentTime+.6)nextTime=context.currentTime+.06;
        let offset=0;
        while(offset+12<=bytes.byteLength){
          const rate=bytes.getUint32(offset+4,true);
          const count=bytes.getUint32(offset+8,true);
          const end=offset+12+count*2;
          if(bytes.getUint32(offset,true)!==0x414d5354||!rate||!count||end>bytes.byteLength){
            throw new Error('Ongeldig audiofragment ontvangen.');
          }
          const buffer=context.createBuffer(1,count,rate);
          const channel=buffer.getChannelData(0);
          for(let i=0;i<count;i++)channel[i]=bytes.getInt16(offset+12+i*2,true)/32768;
          const source=context.createBufferSource();
          source.buffer=buffer;
          source.connect(context.destination);
          source.start(nextTime);
          nextTime+=buffer.duration;
          offset=end;
        }
      }
      switch(response.headers.get('X-Audio-State')){
        case 'no-input': showAudioStatus('iPhone geeft geen app-geluid door.'); break;
        case 'unsupported': showAudioStatus('App-audioformaat niet leesbaar.'); break;
        case 'silent': showAudioStatus('iPhone stuurt alleen stilte.'); break;
        case 'playing': showAudioStatus(''); break;
        default: showAudioStatus('Wachten op app-geluid…');
      }
      await new Promise(resolve=>setTimeout(resolve,150));
    }
  }catch(error){
    if(!session.controller.signal.aborted)showAudioStatus(error.message||'Geluid afspelen mislukt.');
  }finally{
    stopAudio(session);
  }
};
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

private final class AudioClient {
    let id: UUID
    private let connection: NWConnection
    private let queue: DispatchQueue
    private let onClose: (UUID) -> Void
    private var sending = false
    private var pending: [Data] = []
    private var closed = false

    init(id: UUID, connection: NWConnection, queue: DispatchQueue, onClose: @escaping (UUID) -> Void) {
        self.id = id
        self.connection = connection
        self.queue = queue
        self.onClose = onClose
    }

    func start() {
        let header = "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nTransfer-Encoding: chunked\r\nCache-Control: no-store\r\nConnection: keep-alive\r\n\r\n"
        connection.send(content: Data(header.utf8), completion: .contentProcessed { [weak self] error in
            self?.queue.async {
                if error != nil { self?.finish() }
            }
        })
    }

    func offer(_ packet: Data) {
        guard !closed else { return }
        if sending {
            pending.append(packet)
            if pending.count > 8 { pending.removeFirst(pending.count - 8) }
            return
        }
        send(packet)
    }

    func cancel() { finish() }

    private func send(_ packet: Data) {
        sending = true
        var chunk = Data(String(format: "%X\r\n", packet.count).utf8)
        chunk.append(packet)
        chunk.append(Data("\r\n".utf8))
        connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            self.queue.async {
                if error != nil { self.finish(); return }
                self.sending = false
                if !self.pending.isEmpty { self.send(self.pending.removeFirst()) }
            }
        })
    }

    private func finish() {
        guard !closed else { return }
        closed = true
        pending.removeAll()
        connection.cancel()
        onClose(id)
    }
}
