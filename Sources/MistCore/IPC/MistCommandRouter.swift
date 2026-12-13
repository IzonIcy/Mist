import Foundation

/// What the app implements so the socket layer stays free of window code.
public protocol MistCommandHandling: AnyObject {
    /// Runs one already-parsed command and returns the reply for the client.
    func handle(_ command: MistCommand) -> MistResponse
}

/// Turns a socket line into a response: parse, then handle. Kept separate from
/// the server so the whole request path can be tested without a socket.
public struct MistCommandRouter {
    private let handler: MistCommandHandling

    public init(handler: MistCommandHandling) {
        self.handler = handler
    }

    public func route(_ line: String) -> String {
        switch MistCommand.parse(line) {
        case .success(let command):
            return handler.handle(command).encoded()
        case .failure(let error):
            return MistResponse.failure(error.message).encoded()
        }
    }
}
