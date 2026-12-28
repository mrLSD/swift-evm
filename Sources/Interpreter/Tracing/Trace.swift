#if TRACING

import PrimitiveTypes

/// Current state of execution collected in `TraceData`

/// ## Tracing DEFINE options
/// - `TRACE_CALL_TRACE` - Collect `sub-call` trace data as a tree
/// -  `TRACE_GAS_CALC`
/// - `TRACE_STACK_INOUT`
/// - `TRACE_HIDE_UNCHANGED`
/// - `TRACE_HIDE_MEMORY`
/// - `TRACE_HIDE_STACK`
/// - `TRACE_HIDE_STORAGE`
/// - `TRACE_STORAGE_HEX_VALUE`
/// - `TRACE_OPCODE_HEX_VALUE`
public class Trace {
    /// Tracing configuration
    public struct Config {
        /// Collect `sub-call` trace data as a tree
        let callTrace: Bool
        /// Collect additional details about gas calculation
        let gasCalculation: Bool
        /// Show Stack In/Out information if Stack was changed
        let stackInOut: Bool
        /// Hide unchanged `Stack` and `Memory`
        let hideUnchanged: Bool
        /// Hide `Memory` data
        let hideMemory: Bool
        /// Hide `Stack` data
        let hideStack: Bool
        /// Hide Storage data
        let hideStorage: Bool
        /// Show `Storage` value as hex integer
        let storageValueAsHex: Bool
        /// Show `Opcode` as hex integer
        let opcodeAsHex: Bool

        init(callTrace: Bool, gasCalculation: Bool, stackInOut: Bool, hideUnchanged: Bool, hideMemory: Bool, hideStack: Bool, hideStorage: Bool, storageValueAsHex: Bool, opcodeAsHex: Bool) {
            self.callTrace = callTrace
            self.gasCalculation = gasCalculation
            self.stackInOut = stackInOut
            self.hideUnchanged = hideUnchanged
            self.hideMemory = hideMemory
            self.hideStack = hideStack
            self.hideStorage = hideStorage
            self.storageValueAsHex = storageValueAsHex
            self.opcodeAsHex = opcodeAsHex
        }

        /// Init config from `DEFINE` options
        init() {
            #if TRACE_CALL_TRACE
            self.callTrace = true
            #else
            self.callTrace = false
            #endif

            #if TRACE_GAS_CALC
            self.gasCalculation = true
            #else
            self.gasCalculation = false
            #endif

            #if TRACE_STACK_INOUT
            self.stackInOut = true
            #else
            self.stackInOut = false
            #endif

            #if TRACE_HIDE_UNCHANGED
            self.hideUnchanged = true
            #else
            self.hideUnchanged = false
            #endif

            #if TRACE_HIDE_MEMORY
            self.hideMemory = true
            #else
            self.hideMemory = false
            #endif

            #if TRACE_HIDE_STACK
            self.hideStack = true
            #else
            self.hideStack = false
            #endif

            #if TRACE_HIDE_STORAGE
            self.hideStorage = true
            #else
            self.hideStorage = false
            #endif

            #if TRACE_STORAGE_HEX_VALUE
            self.storageValueAsHex = true
            #else
            self.storageValueAsHex = false
            #endif

            #if TRACE_OPCODE_HEX_VALUE
            self.opcodeAsHex = true
            #else
            self.opcodeAsHex = false
            #endif
        }
    }

    /// Trace data
    public class TraceData {
        /// Current PC
        private(set) var pc: Int
        /// Current `Opcode`
        private(set) var opcode: Opcode
        private(set) var depth: Int
        /// Snapshot of the effective memory, since the machine keeps mutating its own `Memory`
        private(set) var memory: [UInt8]?
        /// Contents of the current `Stack`, since the machine keeps mutating its own buffer.
        /// Steps share a snapshot until a stack operation invalidates it.
        private(set) var stack: Stack.Snapshot?
        /// Current `Gas`
        private(set) var gas: Gas
        /// Traced Gas after calculations
        var tracedGas: TraceGas?
        /// Stack In data for current step
        private(set) var stackIn: [U256]?
        /// Stack Out data for current step
        private(set) var stackOut: [U256]?
        /// Storage data for current contract
        private(set) var storage: [U256: U256]?
        /// Sub call traces for tree representation. It should be enabled with `Config.callTrace`
        private(set) var subCallTrace: [TraceData]?

        /// `pc` is passed explicitly because the machine has already advanced it after evaluation.
        init(_ machine: borrowing Machine, _ opcode: Opcode, _ cfg: Config, pc: Int) {
            self.pc = pc
            self.gas = machine.gas
            self.tracedGas = nil
            self.opcode = opcode
            self.depth = 1
            if cfg.hideStack {
                self.stack = nil
            } else {
                // A pop followed by a push of the same word still requires a fresh snapshot.
                self.stack = machine.stack.snapshot()
            }
            #if TRACE_STACK_INOUT
            self.stackIn = cfg.stackInOut ? machine.stack.traceStackIn : nil
            self.stackOut = cfg.stackInOut ? machine.stack.traceStackOut : nil
            #else
            self.stackIn = nil
            self.stackOut = nil
            #endif
            if cfg.hideMemory {
                self.memory = nil
            } else {
                self.memory = machine.memory.get(offset: 0, size: machine.memory.effectiveLength)
            }
            self.storage = nil
            self.subCallTrace = nil
        }
    }

    /// Trace Gas data
    public struct TraceGas {
        private(set) var remaining: UInt64
        private(set) var refunded: Int64
        private(set) var used: UInt64
        private(set) var totalSpent: UInt64

        init(_ remaining: UInt64, _ refunded: Int64, _ used: UInt64, _ totalSpent: UInt64) {
            self.remaining = remaining
            self.refunded = refunded
            self.used = used
            self.totalSpent = totalSpent
        }
    }

    /// Trace data gathering context - details about current contract
    public struct Context {
        let address: H160
    }

    /// Tracing config
    let config: Config
    /// Current contract context
    let context: Context?
    /// Tracing data
    var data: [TraceData] = []
    /// Tracing data before step evaluation
    var beforeEval: TraceData?
    /// Tracing data after step evaluation
    var afterEval: TraceData?

    init() {
        self.config = Config()
        self.context = nil
    }

    init(config: Config, context: Context) {
        self.config = config
        self.context = context
    }

    /// Trace step before Machine opcode evaluation
    func beforeEval(_ machine: borrowing Machine, _ op: Opcode) {
        self.beforeEval = TraceData(machine, op, self.config, pc: machine.pc)
        self.afterEval = nil
    }

    /// Trace step after Machine opcode evaluation; keeps the `pc` of the evaluated opcode.
    func afterEval(_ machine: borrowing Machine) -> Self {
        guard let beforeEval else { return self }
        self.afterEval = TraceData(machine, beforeEval.opcode, self.config, pc: beforeEval.pc)
        return self
    }

    /// Complete tracing behavior's for current step
    func complete() {
        guard let beforeEval else { return }
        guard let current = self.afterEval else { return }
        let usedGas = beforeEval.gas.remaining - current.gas.remaining
        current.tracedGas = TraceGas(current.gas.remaining, current.gas.refunded, usedGas, current.gas.spent)
        self.data.append(current)
    }

    /// Print Trace output
    func printOutput() {
        print("\nTrace:\n")
        for trace in self.data {
            print("{ PC: \(trace.pc), ", terminator: "")
            print("\(trace.opcode), ", terminator: "")
            if let tracedGas = trace.tracedGas {
                print("GAS: \(tracedGas)", terminator: "")
            }
            if !self.config.hideStack {
                print(", Stack: ", terminator: "")
                if let stackValues = trace.stack {
                    let s = stackValues.data.map { value -> String in
                        // Check if it's possible to print number as UInt for short output
                        if value < U256(from: UInt64(UInt.max)) {
                            // The bound above guarantees that the conversion succeeds.
                            hexEncodeNoPad(UInt64(value.getUInt!), uppercase: false)
                        } else {
                            "0x\(value)"
                        }
                    }.joined(separator: ", ")
                    print("[\(s)]", terminator: "")
                } else {
                    print("[]", terminator: "")
                }
            }
            print(" }")
        }
    }
}

extension Trace.TraceGas: CustomStringConvertible {
    public var description: String {
        "Gas { remaining: \(remaining), refunded: \(refunded), used: \(used), totalSpent: \(totalSpent) }"
    }
}

#endif
