/// The outcome of an execution step that either exits or hands control to the caller.
enum Capture<Exit, Trap> {
    /// Execution ended with this result.
    case Exit(Exit)
    /// The caller must handle this value before execution can continue.
    case Trap(Trap)
}
