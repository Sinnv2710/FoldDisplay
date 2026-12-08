import Foundation
import Network

/// Loopback TCP server. The phone reaches it through `adb reverse`. One client at a time (newest wins).
final class Server {
    private let q = DispatchQueue(label: "fd.server", qos: .userInteractive)
    private let listener: NWListener
    private var conn: NWConnection?
    private var rx = Data()
    private var inflight = 0
    private var waitKey = false
    private var config = Data()

    var onClient: ((Bool, (w: Int, h: Int, hz: Int, name: String)?) -> Void)?
    var onKeyRequest: (() -> Void)?
    var onAck: ((Int64) -> Void)?
    var onPong: ((Int64) -> Void)?
    var onStart: (() -> Void)?
    var onStop: (() -> Void)?
    var onClip: ((String) -> Void)?
    var onTouch: ((UInt8, UInt8, UInt16, UInt16) -> Void)?
    private(set) var dropped = 0
    var hasClient: Bool { q.sync { conn != nil } }

    init(port: UInt16) throws {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcp)
        params.requiredInterfaceType = .loopback
        listener = try NWListener(using: params, on: NWEndpoint.Port(rawValue: port)!)
    }

    /// New stream geometry: tell the phone and hold back delta frames until the next key frame.
    func setConfig(width: Int, height: Int, fps: Int, hevc: Bool = false) {
        q.async {
            var c = Data(); c.putU8(hevc ? 2 : 1); c.putU16(UInt16(width)); c.putU16(UInt16(height)); c.putU8(UInt8(fps))
            c.append(Data((Host.current().localizedName ?? ProcessInfo.processInfo.hostName).utf8))   // lets the phone show which Mac it is talking to
            self.config = message(Msg.config, c)
            self.waitKey = true
            if let conn = self.conn, conn.state == .ready { conn.send(content: self.config, completion: .contentProcessed { _ in }) }
        }
    }

    func start() {
        listener.newConnectionHandler = { [weak self] c in self?.q.async { self?.accept(c) } }
        listener.stateUpdateHandler = { if case .failed(let e) = $0 { log("listener failed: \(e)") } }
        listener.start(queue: q)
    }

    private func accept(_ c: NWConnection) {
        conn?.cancel()
        conn = c; rx.removeAll(); inflight = 0; waitKey = false
        c.stateUpdateHandler = { [weak self, weak c] st in
            self?.q.async {
                guard let self = self, let c = c, self.conn === c else { return }
                switch st {
                case .ready:
                    if !self.config.isEmpty { c.send(content: self.config, completion: .contentProcessed { _ in }) }
                    self.receive(c)
                case .failed, .cancelled:
                    log("connection ended: \(st)")
                    self.conn = nil
                    self.onClient?(false, nil)
                default: break
                }
            }
        }
        c.start(queue: q)
    }

    private func receive(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self, weak c] data, _, done, err in
            self?.q.async {
                guard let self = self, let c = c, self.conn === c else { return }
                if let d = data { self.rx.append(d); self.parse() }
                if done || err != nil { c.cancel(); return }
                self.receive(c)
            }
        }
    }

    private func parse() {
        while rx.count >= 5 {
            let type = rx[rx.startIndex]
            let len = Int(rx.u16(1)) << 16 | Int(rx.u16(3))
            guard rx.count >= 5 + len else { return }
            let body = Data(rx.subdata(in: (rx.startIndex + 5)..<(rx.startIndex + 5 + len)))
            rx.removeSubrange(rx.startIndex..<(rx.startIndex + 5 + len))
            switch type {
            case Msg.hello where len >= 6:
                onClient?(true, (Int(body.u16(0)), Int(body.u16(2)), Int(body.u16(4)), String(data: body.dropFirst(6), encoding: .utf8) ?? ""))
            case Msg.ack where len >= 8: onAck?(body.i64(0))
            case Msg.touch where len >= 6: onTouch?(body[body.startIndex], body[body.startIndex + 1], body.u16(2), body.u16(4))
            case Msg.start: onStart?()
            case Msg.stop: onStop?()
            case Msg.clip: if let t = String(data: body, encoding: .utf8) { onClip?(t) }
            case Msg.keyReq: onKeyRequest?()
            case Msg.ping where len >= 8: onPong?(body.i64(0))
            default: break
            }
        }
    }

    /// Newest-frame-wins: when sends back up, drop delta frames until the next key frame.
    func sendVideo(_ nal: Data, key: Bool, captureUs: Int64) {
        q.async {
            guard let c = self.conn, c.state == .ready else { return }
            if key { self.waitKey = false }
            if self.waitKey || (self.inflight >= 3 && !key) {
                if !self.waitKey { self.waitKey = true; self.onKeyRequest?() }
                self.dropped += 1
                return
            }
            var p = Data(capacity: nal.count + 9)
            p.putI64(captureUs); p.putU8(key ? 1 : 0); p.append(nal)
            self.inflight += 1
            c.send(content: message(Msg.video, p), completion: .contentProcessed { [weak self] _ in
                self?.q.async { self?.inflight -= 1 }
            })
        }
    }

    /// Tell the phone the host is here and idle (it shows its Connect button). Also forgets the old stream geometry.
    func sendReady() {
        q.async {
            self.config = Data(); self.waitKey = false
            guard let c = self.conn, c.state == .ready else { return }
            let name = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
            c.send(content: message(Msg.ready, Data(name.utf8)), completion: .contentProcessed { _ in })
        }
    }

    func sendError(_ text: String) {
        q.async {
            guard let c = self.conn, c.state == .ready else { return }
            c.send(content: message(Msg.error, Data(text.utf8)), completion: .contentProcessed { _ in })
        }
    }

    func sendClip(_ text: String) {
        q.async {
            guard let c = self.conn, c.state == .ready else { return }
            c.send(content: message(Msg.clip, Data(text.utf8)), completion: .contentProcessed { _ in })
        }
    }

    func sendPing() {
        q.async {
            guard let c = self.conn, c.state == .ready else { return }
            var p = Data(); p.putI64(hostUs())
            c.send(content: message(Msg.ping, p), completion: .contentProcessed { _ in })
        }
    }

    func stop() { listener.cancel(); conn?.cancel() }
}
