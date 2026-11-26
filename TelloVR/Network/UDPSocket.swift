import Foundation
import Darwin

/// Thread-safe boolean.
final class AtomicFlag {
    private let lock = NSLock()
    private var storage: Bool
    init(_ value: Bool) { storage = value }
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return storage }
        set { lock.lock(); storage = newValue; lock.unlock() }
    }
}

enum UDPSocketError: Error, CustomStringConvertible {
    case create(Int32)
    case bind(port: UInt16, errno: Int32)

    var description: String {
        switch self {
        case .create(let e): return "socket() failed: \(String(cString: strerror(e)))"
        case .bind(let port, let e): return "bind(\(port)) failed: \(String(cString: strerror(e)))"
        }
    }
}

/// Minimal BSD UDP socket with a dedicated high-priority receive thread.
/// BSD sockets are used (instead of Network.framework) for the lowest, most predictable
/// latency on the 11111 video port and so we can receive from any sender (mock server).
final class UDPSocket {
    private let fd: Int32
    private let running = AtomicFlag(false)
    private var receiverStarted = false
    let port: UInt16

    /// - Parameter port: local port to bind (0 = any free port).
    init(port: UInt16, receiveBufferSize: Int32 = 1 << 20) throws {
        let s = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard s >= 0 else { throw UDPSocketError.create(errno) }

        var yes: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(s, SOL_SOCKET, SO_REUSEPORT, &yes, socklen_t(MemoryLayout<Int32>.size))
        var noSigPipe: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        var rcv = receiveBufferSize
        setsockopt(s, SOL_SOCKET, SO_RCVBUF, &rcv, socklen_t(MemoryLayout<Int32>.size))
        // Short receive timeout so the receive thread can notice stop() quickly.
        var tv = timeval(tv_sec: 0, tv_usec: 100_000)
        setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: 0) // INADDR_ANY
        let result = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                bind(s, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard result == 0 else {
            let e = errno
            close(s)
            throw UDPSocketError.bind(port: port, errno: e)
        }
        self.fd = s
        self.port = port
        running.value = true
    }

    deinit {
        // If the receive thread was started it owns the fd and closes it when it exits.
        running.value = false
        if !receiverStarted { close(fd) }
    }

    /// Starts the receive loop. The handler runs on the socket's own thread; the buffer is only
    /// valid for the duration of the call (copy anything you keep).
    func startReceiving(name: String, handler: @escaping (UnsafeRawBufferPointer, sockaddr_in) -> Void) {
        guard !receiverStarted else { return }
        receiverStarted = true
        let fd = self.fd
        let flag = self.running
        let thread = Thread {
            var buffer = [UInt8](repeating: 0, count: 65_536)
            while flag.value {
                var from = sockaddr_in()
                var len = socklen_t(MemoryLayout<sockaddr_in>.size)
                let n: Int = buffer.withUnsafeMutableBytes { raw in
                    withUnsafeMutablePointer(to: &from) { ptr in
                        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                            recvfrom(fd, raw.baseAddress, raw.count, 0, sa, &len)
                        }
                    }
                }
                if n > 0 {
                    guard flag.value else { break }
                    buffer.withUnsafeBytes { raw in
                        handler(UnsafeRawBufferPointer(rebasing: raw[0..<n]), from)
                    }
                } else if n < 0 {
                    let e = errno
                    if e != EAGAIN && e != EWOULDBLOCK && e != EINTR {
                        usleep(20_000) // avoid a hot loop on persistent errors
                    }
                }
            }
            close(fd)
        }
        thread.name = name
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    /// Sends a datagram. Returns 0 on success or the errno value.
    @discardableResult
    func send(_ bytes: [UInt8], host: String, port: UInt16) -> Int32 {
        guard running.value else { return EBADF }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        guard inet_pton(AF_INET, host, &addr.sin_addr) == 1 else { return EINVAL }
        let sent: Int = bytes.withUnsafeBytes { raw in
            withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    sendto(fd, raw.baseAddress, raw.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        return sent < 0 ? errno : 0
    }

    @discardableResult
    func send(_ text: String, host: String, port: UInt16) -> Int32 {
        send(Array(text.utf8), host: host, port: port)
    }

    /// Stops the receive thread (which then closes the socket within ~100 ms).
    func stop() {
        running.value = false
    }
}
