import Foundation
import Darwin

/// Sends one command line and returns the reply body.
///
/// Used by the `mist` executable; kept in the core so a test can round-trip it
/// against a real server without spawning a process.
public enum MistSocketClient {
    /// Sends `line` and returns everything the server wrote, without the
    /// trailing newline.
    public static func send(_ line: String, path: String = MistSocketPath.defaultPath()) throws -> String {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw MistIPCError.socket(errno) }
        defer { close(fd) }

        // A hung app must not hang the shell that called it.
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var connected = false
        try MistSocketAddress.withAddress(path: path) { address, length in
            connected = connect(fd, address, length) == 0
        }
        guard connected else { throw MistIPCError.notRunning }

        var payload = Array((line + "\n").utf8)
        var written = 0
        while written < payload.count {
            let count = payload.withUnsafeMutableBufferPointer { pointer in
                write(fd, pointer.baseAddress! + written, pointer.count - written)
            }
            guard count > 0 else { throw MistIPCError.socket(errno) }
            written += count
        }

        var reply = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = read(fd, &buffer, buffer.count)
            if count <= 0 { break }
            reply.append(buffer, count: count)
        }
        return String(decoding: reply, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
