import Foundation

/// Where the running app listens and where the CLI connects.
///
/// It sits beside the config file so one folder holds everything Mist owns, and
/// `MIST_SOCKET` overrides it so a test can use a throwaway path.
public enum MistSocketPath {
    public static func defaultPath(environ: [String: String] = ProcessInfo.processInfo.environment) -> String {
        if let override = environ["MIST_SOCKET"], !override.isEmpty {
            return override
        }
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("Mist", isDirectory: true)
        let directory = base ?? URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/Mist", isDirectory: true)
        return directory.appendingPathComponent("mist.sock").path
    }
}
