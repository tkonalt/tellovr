import Foundation
import QuartzCore
import Darwin

enum ConnectionStatus: Equatable {
    case idle
    case connecting
    case connected
    case linkLost
    case failed(String)

    var label: String {
        switch self {
        case .idle: return "Idle"
        case .connecting: return "Connecting…"
        case .connected: return "Connected"
        case .linkLost: return "Link lost – reconnecting"
        case .failed(let why): return "Error: \(why)"
        }
    }

    /// True while we have (or recently had) a session with the drone and should keep sending rc.
    var isActive: Bool { self == .connected || self == .linkLost }
}

enum TelloError: Error, Equatable {
    case timeout
    case superseded
    case notConnected
    case drone(String)

    var text: String {
        switch self {
        case .timeout: return "no reply"
        case .superseded: return "cancelled"
        case .notConnected: return "not connected"
        case .drone(let s): return s
        }
    }
}

/// Talks the official Tello SDK over UDP:
///  - commands to <drone>:8889 (replies come back to our source port)
///  - state from the drone on local port 8890
///  - raw H.264 video on local port 11111
///
/// All internal state lives on `queue`. Public callbacks are delivered on the main queue.
final class TelloClient {
    static let commandPort: UInt16 = 8889
    static let statePort: UInt16 = 8890
    static let videoPort: UInt16 = 11111

    /// No packets of any kind for this long while connected = link lost.
    static let linkTimeout: CFTimeInterval = 3.0

    var onStatus: ((ConnectionStatus) -> Void)?
    var onState: ((TelloState) -> Void)?
    var onWifi: ((Int) -> Void)?
    var onNetworkError: ((String) -> Void)?
    /// Auto-find located the drone at a different address (main queue).
    var onDiscovered: ((String) -> Void)?

    private struct Pending {
        let id: Int
        let text: String
        let timeout: TimeInterval
        let completion: (Result<String, TelloError>) -> Void
    }

    private let queue = DispatchQueue(label: "tellovr.control", qos: .userInteractive)
    private let frameStore: FrameStore
    private let recorder: FlightRecorder?

    private var host = AppSettings.defaultDroneIP
    private var generation = 0
    private var commandSocket: UDPSocket?
    private var stateSocket: UDPSocket?
    private var videoSocket: UDPSocket?
    private var timer: DispatchSourceTimer?
    private var status: ConnectionStatus = .idle

    private var lastHeard: CFTimeInterval = 0
    private var lastCommandAttempt: CFTimeInterval = 0
    private var lastStreamonAttempt: CFTimeInterval = 0
    private var lastWifiPoll: CFTimeInterval = 0
    private var lastErrorReport: CFTimeInterval = 0
    private var connectingSince: CFTimeInterval = 0
    private var lastSweep: CFTimeInterval = 0
    private var autoFind = true

    private var inFlight: Pending?
    private var queued: [Pending] = []
    private var nextID = 0

    init(frameStore: FrameStore, recorder: FlightRecorder? = nil) {
        self.frameStore = frameStore
        self.recorder = recorder
    }

    // MARK: - Public API (any thread)

    /// - Parameter autoFind: if the drone doesn't answer at `host`, scan the phone's Wi-Fi subnet
    ///   for it (some Wi-Fi extenders give it a different address).
    func start(host: String, autoFind: Bool = true) {
        queue.async {
            self.autoFind = autoFind
            self.startLocked(host: host)
        }
    }

    func stop() {
        queue.async {
            self.generation += 1
            self.stopLocked()
            self.setStatus(.idle)
        }
    }

    /// Fire-and-forget stick command (no reply from the drone). Also acts as the keep-alive.
    func sendRC(_ rc: RCCommand) {
        queue.async {
            guard self.status.isActive else { return }
            self.sendRaw(rc.commandString)
        }
    }

    /// Sends a command that expects a reply ("ok", "error", or a value). Only one such command is
    /// in flight at a time (the Tello replies have no IDs). `immediate` cancels anything pending
    /// and sends now (used for land).
    func send(_ text: String, timeout: TimeInterval, immediate: Bool = false,
              completion: ((Result<String, TelloError>) -> Void)? = nil) {
        queue.async {
            guard self.status.isActive else {
                DispatchQueue.main.async { completion?(.failure(.notConnected)) }
                return
            }
            self.enqueue(text, timeout: timeout, immediate: immediate) { result in
                DispatchQueue.main.async { completion?(result) }
            }
        }
    }

    /// Stops the motors immediately. Bypasses the command queue and is sent regardless of state.
    func emergency() {
        queue.async {
            self.cancelAll(.superseded)
            self.sendRaw("emergency")
            self.sendRaw("emergency") // UDP may drop one; the command is idempotent
        }
    }

    // MARK: - Lifecycle

    private func startLocked(host: String) {
        stopLocked()
        generation += 1
        let myGeneration = generation
        self.host = host
        frameStore.clear()

        do {
            let cmd = try UDPSocket(port: 0, receiveBufferSize: 64 * 1024)
            cmd.startReceiving(name: "tello.cmd") { [weak self] bytes, from in
                let text = String(decoding: bytes, as: UTF8.self)
                let source = NetworkInterfaces.string(from: from)
                guard let self else { return }
                self.queue.async { self.handleResponse(text, from: source) }
            }
            commandSocket = cmd

            let state = try UDPSocket(port: TelloClient.statePort, receiveBufferSize: 64 * 1024)
            state.startReceiving(name: "tello.state") { [weak self] bytes, _ in
                guard let self, let parsed = TelloState.parse(String(decoding: bytes, as: UTF8.self)) else { return }
                self.queue.async { self.handleState(parsed) }
            }
            stateSocket = state

            let pipeline = VideoPipeline(frameStore: frameStore, recorder: recorder)
            let video = try UDPSocket(port: TelloClient.videoPort, receiveBufferSize: 4 * 1024 * 1024)
            video.startReceiving(name: "tello.video") { bytes, _ in
                pipeline.push(bytes)
            }
            videoSocket = video
        } catch {
            stopLocked()
            setStatus(.failed("\(error)"))
            queue.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, self.generation == myGeneration else { return }
                self.startLocked(host: host)
            }
            return
        }

        lastCommandAttempt = 0
        lastStreamonAttempt = 0
        lastWifiPoll = 0
        lastHeard = 0
        lastSweep = 0
        connectingSince = CACurrentMediaTime()
        setStatus(.connecting)

        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: .milliseconds(250), leeway: .milliseconds(20))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    private func stopLocked() {
        timer?.cancel()
        timer = nil
        cancelAll(.notConnected)
        commandSocket?.stop(); commandSocket = nil
        stateSocket?.stop(); stateSocket = nil
        videoSocket?.stop(); videoSocket = nil
    }

    // MARK: - State machine (queue)

    private func tick() {
        let now = CACurrentMediaTime()
        let videoAge = frameStore.secondsSinceLastFrame
        let heardAge = min(now - lastHeard, videoAge)

        switch status {
        case .connecting, .linkLost:
            if status == .connecting && autoFind && now - connectingSince > 3.0 && now - lastSweep > 8.0 {
                sweep()
            }
            if inFlight == nil && now - lastCommandAttempt >= 1.0 {
                lastCommandAttempt = now
                // Entering SDK mode. Repeated every second until the drone answers.
                enqueue("command", timeout: 0.9, immediate: false) { [weak self] result in
                    guard let self else { return }
                    if case .success = result {
                        self.lastHeard = CACurrentMediaTime()
                        self.setStatus(.connected)
                        self.requestStream()
                    }
                }
            }
        case .connected:
            if heardAge > TelloClient.linkTimeout {
                cancelAll(.notConnected)
                lastCommandAttempt = 0
                setStatus(.linkLost)
                return
            }
            if videoAge > 2.5 && now - lastStreamonAttempt > 3.0 {
                requestStream()
            }
            if inFlight == nil && queued.isEmpty && now - lastWifiPoll > 5.0 {
                lastWifiPoll = now
                enqueue("wifi?", timeout: 1.5, immediate: false) { [weak self] result in
                    if case .success(let reply) = result,
                       let snr = Int(reply.trimmingCharacters(in: .whitespacesAndNewlines)) {
                        DispatchQueue.main.async { self?.onWifi?(snr) }
                    }
                }
            }
        case .idle, .failed:
            break
        }
    }

    private func requestStream() {
        lastStreamonAttempt = CACurrentMediaTime()
        enqueue("streamon", timeout: 2.0, immediate: false) { _ in }
    }

    private func handleState(_ state: TelloState) {
        lastHeard = CACurrentMediaTime()
        DispatchQueue.main.async { [weak self] in self?.onState?(state) }
    }

    /// Sends "command" to every host on the phone's Wi-Fi subnet. Whoever answers "ok" is a Tello.
    private func sweep() {
        lastSweep = CACurrentMediaTime()
        guard let socket = commandSocket else { return }
        let hosts = NetworkInterfaces.candidateHosts(excluding: host)
        for h in hosts {
            socket.send("command", host: h, port: TelloClient.commandPort)
        }
    }

    private func handleResponse(_ raw: String, from source: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !source.isEmpty && source != host {
            // A reply from another address: only meaningful as an auto-find hit while connecting.
            if status == .connecting, text.lowercased() == "ok", AppSettings.isValidIPv4(source) {
                host = source
                lastCommandAttempt = 0 // connect to it on the next tick
                cancelAll(.superseded)
                DispatchQueue.main.async { [weak self] in self?.onDiscovered?(source) }
            }
            return
        }
        lastHeard = CACurrentMediaTime()
        guard let pending = inFlight else { return } // late / unsolicited reply
        inFlight = nil
        if text.lowercased().hasPrefix("error") {
            pending.completion(.failure(.drone(text)))
        } else {
            pending.completion(.success(text))
        }
        pump()
    }

    private func setStatus(_ new: ConnectionStatus) {
        guard new != status else { return }
        status = new
        DispatchQueue.main.async { [weak self] in self?.onStatus?(new) }
    }

    // MARK: - Command queue (queue)

    private func enqueue(_ text: String, timeout: TimeInterval, immediate: Bool,
                         completion: @escaping (Result<String, TelloError>) -> Void) {
        nextID += 1
        let item = Pending(id: nextID, text: text, timeout: timeout, completion: completion)
        if immediate {
            cancelAll(.superseded)
        }
        queued.append(item)
        pump()
    }

    private func pump() {
        guard inFlight == nil, !queued.isEmpty else { return }
        let item = queued.removeFirst()
        inFlight = item
        sendRaw(item.text)
        let id = item.id
        queue.asyncAfter(deadline: .now() + item.timeout) { [weak self] in
            guard let self, let current = self.inFlight, current.id == id else { return }
            self.inFlight = nil
            current.completion(.failure(.timeout))
            self.pump()
        }
    }

    private func cancelAll(_ error: TelloError) {
        let all = (inFlight.map { [$0] } ?? []) + queued
        inFlight = nil
        queued.removeAll()
        for p in all { p.completion(.failure(error)) }
    }

    private func sendRaw(_ text: String) {
        guard let socket = commandSocket else { return }
        let err = socket.send(text, host: host, port: TelloClient.commandPort)
        guard err != 0 else { return }
        let now = CACurrentMediaTime()
        guard now - lastErrorReport > 2.0 else { return }
        lastErrorReport = now
        var message = "Can't reach \(host): \(String(cString: strerror(err)))."
        if err == EHOSTUNREACH || err == ENETUNREACH || err == EPERM || err == EADDRNOTAVAIL {
            message += " Join the drone's Wi-Fi and allow Local Network access for TelloVR in Settings → Privacy & Security → Local Network."
        }
        DispatchQueue.main.async { [weak self] in self?.onNetworkError?(message) }
    }
}
