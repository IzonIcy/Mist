import Foundation
import Darwin

/// A one-line request, one-line reply server on a unix socket.
///
/// The handler runs on the server's serial queue, so replies never interleave.
/// Commands are cheap by design; a handler that blocks would stall the CLI, not
/// the window manager, because the app's own state changes hop to the main
/// thread.
public final class MistSocketServer: @unchecked Sendable {
    private let path: String
    private let handler: (String) -> String
    private let logger: Logger
    private let queue = DispatchQueue(label: "dev.mist.ipc")
    private var listenFD: Int32 = -1
    private var isRunning = false

    public init(path: String = MistSocketPath.defaultPath(),
                logger: Logger = .shared,
                handler: @escaping (String) -> String) {
        self.path = path
        self.handler = handler
        self.logger = logger
    }

    /// Binds the socket and starts accepting. A stale socket file from a crash
    /// is removed first, since a bound socket has no owner after the process
    /// dies.
    public func start() throws {
        let directory = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        unlink(path)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw MistIPCError.socket(errno) }

        do {
            try MistSocketAddress.withAddress(path: path) { address, length in
                guard bind(fd, address, length) == 0 else { throw MistIPCError.socket(errno) }
            }
        } catch {
            close(fd)
            throw error
        }
        guard listen(fd, 16) == 0 else {
            close(fd)
            throw MistIPCError.socket(errno)
        }

        listenFD = fd
        isRunning = true
        queue.async { [weak self] in self?.acceptLoop(fd) }
        logger.info("IPC listening on \(path)")
    }

    public func stop() {
        isRunning = false
        if listenFD >= 0 {
            close(listenFD)
            listenFD = -1
        }
        unlink(path)
    }

    private func acceptLoop(_ fd: Int32) {
        while isRunning {
            let client = accept(fd, nil, nil)
            guard client >= 0 else {
                if !isRunning { return }
                // A transient accept failure must not spin the queue.
                usleep(20_000)
                continue
            }
            serve(client)
        }
    }

    private func serve(_ client: Int32) {
        defer { close(client) }
        var buffer = [UInt8](repeating: 0, count: 4096)
        var request = Data()
        while true {
            let count = read(client, &buffer, buffer.count)
            if count <= 0 { break }
            request.append(buffer, count: count)
            if request.contains(0x0A) { break }
        }
        let line = String(decoding: request, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let reply = handler(line) + "\n"
        var bytes = Array(reply.utf8)
        var written = 0
        while written < bytes.count {
            let count = bytes.withUnsafeMutableBufferPointer { pointer in
                write(client, pointer.baseAddress! + written, pointer.count - written)
            }
            if count <= 0 { break }
            written += count
        }
    }
}

public enum MistIPCError: Error, CustomStringConvertible {
    case socket(Int32)
    case pathTooLong(String)
    case notRunning

    public var description: String {
        switch self {
        case .socket(let code):
            return "socket error: \(String(cString: strerror(code)))"
        case .pathTooLong(let path):
            return "socket path is too long: \(path)"
        case .notRunning:
            return "Mist is not running (no socket to connect to)"
        }
    }
}

enum MistSocketAddress {
    static func withAddress<T>(path: String,
                               _ body: (UnsafePointer<sockaddr>, socklen_t) throws -> T) throws -> T {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = path.utf8CString
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else {
            throw MistIPCError.pathTooLong(path)
        }
        withUnsafeMutablePointer(to: &address.sun_path) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: bytes.count) { destination in
                for (index, byte) in bytes.enumerated() { destination[index] = byte }
            }
        }
        return try withUnsafePointer(to: &address) { pointer in
            try pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                try body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }
}
