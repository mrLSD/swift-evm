import PrimitiveTypes

public final class Runtime {
    var machine: Machine

    init(
        code: [UInt8], data: [UInt8], gasLimit: UInt64, memoryLimit: Int, context: Machine.Context,
        state: ExecutionState, handler: InterpreterHandler, hardFork: HardFork
    ) {
        self.machine = Machine(
            data: data, code: code, gasLimit: gasLimit, memoryLimit: memoryLimit,
            context: context, state: state, handler: handler, hardFork: hardFork
        )
    }
}
