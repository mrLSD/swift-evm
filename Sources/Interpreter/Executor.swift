import PrimitiveTypes

/// Owner of the state that message calls run over. Every rule is selected by `hardFork`, from Frontier
/// onward; there is no separate configuration. The caller keeps `hardFork` consistent with the state's
/// metadata, whose `accessed` data exists from Berlin.
public final class Executor {
    /// EVM call depth limit: 1024
    static let callStackLimit: UInt = 1024
    /// Current substate. `enter`/`exit` keep the object identity, so the reference never changes.
    let state: MemoryState
    /// Hard fork of the whole execution; passed explicitly to every runtime.
    let hardFork: HardFork
    /// Memory limit of every machine created by this executor.
    let memoryLimit: Int

    init(state: MemoryState, hardFork: HardFork, memoryLimit: Int = Int.max) {
        self.state = state
        self.hardFork = hardFork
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
}

extension Executor: InterpreterHandler {
    public func beforeOpcodeExecution(machine: Machine, opcode: Opcode?) -> Machine.ExitError? {
        // Opcode handlers charge Machine.gas; charging here would count it twice.
        return nil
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
