import Foundation

/// Severity of a log message.
public enum LogLevel: Int, Comparable, Sendable {
    case debug = 0
    case info = 1
    case warning = 2
    case error = 3

    public static func < (lhs: LogLevel, rhs: LogLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// Short label used in the emitted line.
    public var label: String {
        switch self {
        case .debug: return "DEBUG"
        case .info: return "INFO"
        case .warning: return "WARNING"
        case .error: return "ERROR"
        }
    }
}

/// A destination that accepts fully rendered log lines.
public protocol LogSink: AnyObject {
    /// Writes one pre-rendered log line (the logger appends the newline).
    func write(line: String)
}

/// Writes log lines to standard error.
public final class StandardErrorSink: LogSink {
    private let file: UnsafeMutablePointer<FILE>

    public init(file: UnsafeMutablePointer<FILE> = stderr) {
        self.file = file
    }

    public func write(line: String) {
        fputs(line, file)
    }
}

/// Structured, thread-safe logger for the whole app.
///
/// Every call renders one line prefixed with the level label. There is
/// intentionally no other console output, and the sink is injectable so tests
/// can capture output instead of writing to the test runner's stderr.
public final class Logger: @unchecked Sendable {
    /// Messages below this level are dropped before rendering.
    public var minimumLevel: LogLevel {
        get { lock.withLock { _minimumLevel } }
        set { lock.withLock { _minimumLevel = newValue } }
    }

    private let sink: LogSink
    private let lock = NSLock()
    private var _minimumLevel: LogLevel

    public init(minimumLevel: LogLevel = .info, sink: LogSink = StandardErrorSink()) {
        self._minimumLevel = minimumLevel
        self.sink = sink
    }

    public static let shared = Logger()

    public func debug(_ message: @autoclosure () -> String) {
        log(.debug, message())
    }

    public func info(_ message: String) {
        log(.info, message)
    }

    public func warning(_ message: String) {
        log(.warning, message)
    }

    public func error(_ message: String) {
        log(.error, message)
    }

    public func error(_ message: String, error: any Error) {
        log(.error, "\(message): \(String(describing: error))")
    }

    public func log(_ level: LogLevel, _ message: String) {
        guard level >= minimumLevel else { return }
        sink.write(line: "\(timestamp)\t\(level.label)\t\(message)\n")
    }

    /// Renders the wall-clock time as `yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX`.
    ///
    /// A fresh formatter per call keeps this thread-safe without a shared
    /// global. Logging is not a hot path.
    private var timestamp: String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date())
    }
}
