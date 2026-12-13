import Foundation
import Testing
@testable import MistCore

@Suite("Command transport")
struct MistSocketTests {
    private final class Recorder: MistCommandHandling {
        var seen: [MistCommand] = []
        func handle(_ command: MistCommand) -> MistResponse {
            seen.append(command)
            return MistResponse(ok: true, message: "handled", state: nil)
        }
    }

    private static func temporaryPath() -> String {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("mist-test-\(UUID().uuidString).sock")
            .path
    }

    @Test func roundTripsOneCommand() throws {
        let path = Self.temporaryPath()
        let recorder = Recorder()
        let router = MistCommandRouter(handler: recorder)
        let server = MistSocketServer(path: path) { router.route($0) }
        try server.start()
        defer { server.stop() }

        let reply = try MistSocketClient.send("query", path: path)
        #expect(reply.contains("\"ok\":true"))
        #expect(recorder.seen == [.query])
    }

    @Test func returnsAParseErrorAsJson() throws {
        let path = Self.temporaryPath()
        let recorder = Recorder()
        let router = MistCommandRouter(handler: recorder)
        let server = MistSocketServer(path: path) { router.route($0) }
        try server.start()
        defer { server.stop() }

        let reply = try MistSocketClient.send("frobnicate", path: path)
        #expect(reply.contains("\"ok\":false"))
        #expect(reply.contains("unknown command 'frobnicate'"))
        #expect(recorder.seen.isEmpty)
    }

    @Test func connectingWithNoServerFails() {
        #expect(throws: MistIPCError.self) {
            _ = try MistSocketClient.send("query", path: Self.temporaryPath())
        }
    }

    @Test func stateEncodesAsOneLine() throws {
        let state = MistState(
            activeWorkspace: "1",
            windows: [MistWindowState(id: "w1", app: "Safari", title: "Docs", floating: false, workspace: "1",
                                      frame: MistRect(x: 0, y: 0, width: 100, height: 200))],
            workspaces: [MistWorkspaceState(id: "1", active: true, layout: "bsp", windows: 1)]
        )
        let text = MistResponse(ok: true, message: "state", state: state).encoded()
        #expect(!text.contains("\n"))
        let decoded = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
        #expect(decoded?["ok"] as? Bool == true)
        let windows = (decoded?["state"] as? [String: Any])?["windows"] as? [[String: Any]]
        #expect(windows?.first?["app"] as? String == "Safari")
    }
}
