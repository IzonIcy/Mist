import Foundation
import Combine

/// A typed, decoupled publish/subscribe bus.
///
/// Modules that observe the outside world push events here; modules that react
/// subscribe here. Nothing knows who is listening.
public enum Event: Sendable {
    /// Accessibility permission status changed.
    case accessibilityPermissionChanged(isGranted: Bool)
}

/// Provides `Event`-typed streams to every module.
public protocol EventPublishing: AnyObject {
    /// Publishes the given event to all subscribers.
    func publish(_ event: Event)

    /// The publisher every module subscribes through.
    var events: AnyPublisher<Event, Never> { get }
}

/// Default `EventPublishing` implementation backed by a `PassthroughSubject`.
public final class EventBus: EventPublishing {
    private let subject = PassthroughSubject<Event, Never>()

    public init() {}

    public func publish(_ event: Event) {
        subject.send(event)
    }

    public var events: AnyPublisher<Event, Never> {
        subject.eraseToAnyPublisher()
    }
}
