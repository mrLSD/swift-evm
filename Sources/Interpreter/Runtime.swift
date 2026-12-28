import PrimitiveTypes

public final class Runtime {
    var machine: Machine

    /// Prepares an unstarted machine with fresh memory and the gas reserved by its caller.
    init(
        code: [UInt8], data: [UInt8], gasLimit: UInt64, memoryLimit: UInt,
        context: Machine.Context, handler: InterpreterHandler, hardFork: HardFork
    ) {
        self.machine = Machine(
            data: data, code: code, gasLimit: gasLimit, memoryLimit: memoryLimit,
            context: context, handler: handler, hardFork: hardFork
        )
    }
}
