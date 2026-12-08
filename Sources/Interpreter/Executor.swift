import PrimitiveTypes

/// Owner of the state that message calls run over. Every rule is selected by `hardFork`, from Frontier onward.
/// The transaction's metadata supplies the fork for both the state's access journal and the runtimes
/// prepared by this executor.
public final class Executor {
    /// EVM call depth limit: 1024
    static let callStackLimit: UInt = 1024
    /// Current substate. `enter`/`exit` keep the object identity, so the reference never changes.
    let state: MemoryState
    /// Hard fork of the whole execution, read from the current frame's metadata and passed explicitly to every runtime.
    var hardFork: HardFork {
        state.metadata.hardFork
    }

    /// Memory limit of every machine created by this executor.
    let memoryLimit: Int

    /// Identifies the operation that opened a runtime frame so the caller can handle its result on exit.
    enum RuntimeKind: Equatable {
        /// A message call to the original address, including when its code is delegated.
        case Call(H160)
    }

    /// A runtime owned by the caller's frame stack.
    struct TaggedRuntime {
        let kind: RuntimeKind
        let inner: Runtime
    }

    /// Creates an executor over the supplied state, preserving its current substate and access journal.
    ///
    /// - Parameters:
    ///   - state: The transaction state whose metadata selects the execution rules.
    ///   - memoryLimit: The maximum memory size in bytes for each machine created by this executor.
    init(state: MemoryState, memoryLimit: Int = Int.max) {
        self.state = state
        self.memoryLimit = memoryLimit
    }

    /// Checks whether an account visible in the current substate exists under this hard fork's rules.
    ///
    /// - Parameter address: The address to look up.
    /// - Returns: Before Spurious Dragon, any present account qualifies. From Spurious Dragon, it must also be nonempty.
    func exists(address: H160) -> Bool {
        guard state.exists(address: address) else {
            return false
        }
        // EIP-161 defines an empty account by zero balance, zero nonce and empty code.
        return !hardFork.isSpuriousDragon() || !state.isEmpty(address: address)
    }

    /// Warms the transaction sender, destination and access-list addresses and storage slots from Berlin
    /// (EIP-2929 and EIP-2930). From Shanghai, the block's coinbase also starts warm (EIP-3651).
    /// Entries are recorded in the current substate so child calls inherit them.
    /// Precompile addresses are not warmed as a set; one starts warm only when it is one of the addresses above.
    func warmAddressesAndStorage(caller: H160, address: H160, accessList: [AccessListItem]) {
        guard hardFork.isBerlin() else {
            return
        }

        state.metadata.accessAddress(caller)
        state.metadata.accessAddress(address)
        if hardFork.isShanghai() {
            let coinbase = state.blockCoinbase()
            state.metadata.accessAddress(coinbase)
        }

        for item in accessList {
            state.metadata.accessAddress(item.address)
            for key in item.storageKeys {
                state.metadata.accessStorage(address: item.address, key: key)
            }
        }
    }

    /// Returns the code for a top-level call, resolving one delegation level from Prague onward.
    /// The delegate is warmed in the current substate; its code is returned without following further delegations.
    ///
    /// - Parameter codeAddress: The account whose code is requested.
    /// - Returns: The account's own code, or the code at its delegation target.
    func authorityCode(codeAddress: H160) -> [UInt8] {
        guard hardFork.isPrague() else {
            return state.code(address: codeAddress)
        }
        switch state.authorityCode(codeAddress) {
        case .Code(let code):
            return code
        case .Delegated(let target):
            state.metadata.accessAddress(target)
            return state.code(address: target)
        }
    }

    /// Prepares a top-level bytecode call with up to `targetGas`, capped at the parent's remaining gas.
    /// This path supports calls whose recipient and any delegation target are outside the precompile set.
    /// On success the caller owns the unstarted runtime and must close the open substate.
    /// A depth or transfer failure reverts the child, restores its reserved gas and returns an empty output.
    func callInner(
        codeAddress: H160, transfer: Transfer, input: consuming [UInt8], targetGas: UInt64, context: Machine.Context
    ) -> Capture<(reason: Machine.ExitReason, output: [UInt8]), TaggedRuntime> {
        let gasLimit = state.metadata.calcGasLimitAndRecord(targetGas: targetGas)
        // Resolve delegation in the parent so the child sees a warm target on its first access.
        // Reverting the child preserves that parent entry.
        let code = authorityCode(codeAddress: codeAddress)

        state.enter(gasLimit: gasLimit, isStatic: false)
        state.touch(address: context.targetAddress)

        if let depth = state.metadata.depth {
            if depth > Self.callStackLimit {
                state.exitRevert()
                return .Exit((.Error(.CallTooDeep), []))
            }
        }
        if case .failure(let error) = state.transfer(transfer: transfer) {
            state.exitRevert()
            return .Exit((.Error(error), []))
        }

        // Precompile dispatch belongs here, before creating a bytecode runtime.
        let runtime = Runtime(code: code, data: input, gasLimit: gasLimit, memoryLimit: memoryLimit,
                              context: context, state: ExecutionState(), handler: self, hardFork: hardFork)
        return .Trap(TaggedRuntime(kind: .Call(codeAddress), inner: runtime))
    }
}

extension Executor: InterpreterHandler {
    public func beforeOpcodeExecution(machine: Machine, opcode: Opcode?) -> Machine.ExitError? {
        // Opcode handlers charge Machine.gas; charging here would count it twice.
        return nil
    }

    public func isCold(address: H160) -> Bool {
        return state.isCold(address)
    }

    public func warmTarget(address: H160) {
        state.metadata.accessAddress(address)
    }

    public func balance(address: H160) -> U256 {
        return state.basic(address: address).balance
    }

    public func code(address: H160) -> [UInt8] {
        return state.code(address: address)
    }

    /// Returns the account's own code hash. For an EIP-7702 delegation, this is the hash of the designation.
    ///
    /// - Parameter address: The account queried by EXTCODEHASH.
    /// - Returns: Zero if the account does not exist under the current fork's rules, or its code hash otherwise.
    public func codeHash(address: H160) -> H256 {
        let hash = state.codeHash(address: address)
        // EIP-1052: only the empty-code hash needs an existence check to distinguish live and dead accounts.
        guard hash == .KECCAK_EMPTY else {
            return hash
        }
        return exists(address: address) ? hash : .ZERO
    }

    public func storage(address: H160, index: H256) -> H256 {
        return state.storage(address: address, index: index)
    }

    public func originalStorage(address: H160, index: H256) -> H256 {
        return state.originalStorage(address: address, index: index)
    }

    public func setStorage(address: H160, index: H256, value: H256) {
        state.setStorage(address: address, key: index, value: value)
    }

    public func tload(address: H160, index: H256) -> U256 {
        return U256(from: state.getTStorage(address: address, key: index))
    }

    public func tstore(address: H160, index: H256, value: U256) {
        state.setTStorage(address: address, key: index, value: H256(from: value))
    }

    public func gasPrice() -> U256 {
        return state.gasPrice()
    }

    public func getBlobHash(index: UInt) -> U256? {
        return state.getBlobHash(index: index)
    }

    public func origin() -> H160 {
        return state.origin()
    }

    public func chainId() -> U256 {
        return state.chainId()
    }

    public func coinbase() -> H160 {
        return state.blockCoinbase()
    }

    public func blockHash(number: U256) -> H256? {
        return state.blockHash(number: number)
    }

    public func blockTimestamp() -> U256 {
        return state.blockTimestamp()
    }

    public func blockNumber() -> U256 {
        return state.blockNumber()
    }

    public func blockDifficulty() -> U256 {
        return state.blockDifficulty()
    }

    public func blockRandomness() -> H256? {
        return state.blockRandomness()
    }

    public func blockGasLimit() -> U256 {
        return state.blockGasLimit()
    }

    public func blockBaseFeePerGas() -> U256 {
        return state.blockBaseFeePerGas()
    }

    public func blobBaseFee() -> U128? {
        return state.blobGasPrice()
    }

    public func isStatic() -> Bool {
        return state.metadata.isStatic
    }

    public func log(address: H160, topics: [H256], data: [UInt8]) {
        state.log(address: address, topics: topics, data: data)
    }
}
