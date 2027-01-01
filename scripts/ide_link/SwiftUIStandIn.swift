// The few names of SwiftUI that the app's models mention, so that its IDE engine can run on Linux
// against the real service. It draws nothing.
public struct Color: Hashable, Sendable {
    public static let blue = Color(), green = Color(), orange = Color(), white = Color()
}

public protocol ObservableObject: AnyObject {}

@propertyWrapper public struct Published<Value> {
    public var wrappedValue: Value
    public init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
}

@propertyWrapper public struct Binding<Value> {
    private let read: () -> Value, write: (Value) -> Void
    public init(get: @escaping () -> Value, set: @escaping (Value) -> Void) { (read, write) = (get, set) }
    public var wrappedValue: Value { get { read() } nonmutating set { write(newValue) } }
}
