import PrimitiveTypes

/// Owner of the state that message calls run over. Every rule is selected by `hardFork`, from Frontier onward.
/// The transaction's metadata supplies the fork for both the state's access journal and the runtimes
/// prepared by this executor.
public final class Executor {
    /// EVM call depth limit: 1024
    static let callStackLimit: UInt = 1024
    /// Current substate. `enter`/`exit` keep the object identity, so the reference never changes.
    let state: MemoryState
    /// Pays intrinsic gas, holds transaction refunds and reserves the top-level execution budget.
    /// Once a machine starts, only its own meter pays for opcodes and memory.
    var gasometer: Gas

    /// Hard fork of the whole execution, passed explicitly to each runtime.
    var hardFork: HardFork {
        state.metadata.hardFork
    }

    /// Memory limit in bytes of every machine created by this executor.
    let memoryLimit: UInt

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
    ///   - gasLimit: Transaction gas limit before intrinsic gas is charged.
    ///   - memoryLimit: The maximum memory size in bytes for each machine created by this executor.
    ///     The default sets no explicit limit.
    init(state: MemoryState, gasLimit: UInt64, memoryLimit: UInt = .max) {
        self.state = state
        self.gasometer = Gas(limit: gasLimit)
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

    /// Charge the transaction once, before preparing any frames. Only the root retains the calldata floor.
    func recordTransaction(cost: TransactionCost) -> Result<Void, Machine.ExitError> {
        gasometer.recordTransaction(cost: cost, hardFork: hardFork)
    }

    /// Records the intrinsic gas of a contract-creation transaction before warming its access list.
    /// The caller validates the initcode size before this step (EIP-3860). This charge applies at
    /// transaction entry only. CREATE and CREATE2 instructions pay their own opcode costs.
    ///
    /// - Returns: `.failure(.OutOfGas)` if the budget or calldata floor check fails.
    func recordCreateTransactionCost(initCode: [UInt8], accessList: [AccessListItem]) -> Result<Void, Machine.ExitError> {
        let cost = GasCost.createTransactionCost(data: initCode, accessList: accessList)
        return recordTransaction(cost: cost)
    }

    /// Gas payable for the transaction once the top-level frame has closed.
    /// Cap the refund on a snapshot so reading the result preserves the root's refund counter.
    /// The EIP-7623 floor applies after the refund and never reduces the gas available to a frame.
    func usedGas() -> UInt64 {
        var gasometer = self.gasometer
        gasometer.setFinalRefund(isLondon: hardFork.isLondon())
        // The capped refund is nonnegative and cannot exceed the gas spent.
        return max(gasometer.spent - UInt64(gasometer.refunded), gasometer.floorGas)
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

    /// EIP-161 emptiness of an authority, using its basic fields and its own code read in steps 5 and 6
    /// of EIP-7702. Both must describe the same account before the delegation is updated.
    ///
    /// The result must agree with `MemoryState.isEmpty(address:)` at that point without another state lookup.
    static func isAuthorityAccountEmpty(basic: BasicAccount, code: [UInt8]) -> Bool {
        basic.balance.isZero && basic.nonce == 0 && code.isEmpty
    }

    /// Applies an EIP-7702 authorization list to the root state before the first call frame, from Prague onward.
    ///
    /// The caller checks the chain ID and recovers the authority (steps 1 and 3), reporting the result
    /// in `Authorization.isValid`. This method checks the nonce bound (step 2) and applies steps 4–9.
    /// Entries are processed in order. Each accepted entry sets or clears the delegation and increments the
    /// authority's nonce, so later entries for the same authority see the updated code and nonce.
    /// An entry rejected for its code or account nonce still warms the authority for transaction execution.
    ///
    /// Step 7 refunds an accepted entry only if its authority was nonempty under EIP-161 immediately
    /// before the update. An account can exist in the backend or journal and still be empty.
    ///
    /// See [EIP-7702, Behavior](https://eips.ethereum.org/EIPS/eip-7702#behavior).
    func authorizedAccounts(_ authorizationList: [Authorization]) {
        guard hardFork.isPrague() else {
            return
        }

        var refundedAccounts: UInt64 = 0
        var warmAuthority: [H160] = []
        warmAuthority.reserveCapacity(authorizationList.count)
        for authorization in authorizationList {
            // Steps 1 and 3: the caller checked the chain ID (zero or the current chain) and recovered the
            // authority from the signature. A failed check skips this entry without warming an address.
            guard authorization.isValid else {
                continue
            }

            // Step 2: the authorized nonce must leave room for the increment in step 9.
            guard authorization.nonce < UInt64.max else {
                continue
            }

            let authority = authorization.authority
            // Step 4: include the authority in the EIP-2929 warm set even if step 5 or 6 rejects the entry.
            warmAuthority.append(authority)

            // Step 5: only empty code or an existing delegation designation (0xef0100 + 20 bytes) is eligible.
            let code = state.code(address: authority)
            guard code.isEmpty || Authorization.isDelegated(code: code) else {
                continue
            }

            // Step 6: match the authority's current nonce, including increments from earlier entries.
            let basic = state.basic(address: authority)
            guard basic.nonce == authorization.nonce else {
                continue
            }

            // EIP-7702 step 7: only a nonempty authority earns PER_EMPTY_ACCOUNT_COST minus PER_AUTH_BASE_COST.
            // An existence check would also count empty accounts. Use the fields from steps 5 and 6
            // before setCode or the nonce increment can change the result.
            if !Self.isAuthorityAccountEmpty(basic: basic, code: code) {
                refundedAccounts += 1
            }

            // Step 8: the zero target clears the code. Every other target installs 0xef0100 + its address.
            let delegationClearing = authorization.address == .ZERO
            state.setCode(address: authority, code: delegationClearing ? [] : authorization.delegationCode(), basic: basic)

            // Step 9: both setting and clearing consume the nonce. Steps 2 and 6 rule out overflow.
            _ = state.incNonce(address: authority)

            // Keep the cached target consistent with the accepted designation before processing the next entry.
            if delegationClearing {
                state.metadata.removeAuthority(authority)
            } else {
                state.metadata.addAuthority(authority: authority, address: authorization.address)
            }
        }

        // Merge all step 4 addresses into the transaction journal, including those from rejected entries.
        state.metadata.accessAddresses(warmAuthority)
        // This refund survives a revert or exceptional halt of the top-level call.
        gasometer.recordAuthorityRefund(refundedAccounts: refundedAccounts)
    }

    /// Returns the code for a call, resolving one delegation level from Prague onward.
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

    /// Reserves the top-level call's budget from the transaction and returns it in full if preparation fails.
    /// On success the caller owns the unstarted runtime and must settle the frame when execution ends.
    func callInner(
        codeAddress: H160, transfer: Transfer, input: consuming [UInt8], targetGas: UInt64, context: Machine.Context
    ) -> Capture<(reason: Machine.ExitReason, output: [UInt8]), TaggedRuntime> {
        let gasLimit = gasometer.calcGasLimitAndRecord(targetGas: targetGas)
        let result = prepareCall(codeAddress: codeAddress, transfer: transfer, input: input, gasLimit: gasLimit, context: context)
        if case .Exit = result {
            gasometer.returnGas(remaining: gasLimit)
        }

        return result
    }

    /// Prepares a bytecode call without charging a second time. The transaction reserves the top-level
    /// budget; a nested CALL pays from the parent machine instead. On rejection no child journal exists
    /// and the caller must return the budget to the same meter. Precompiles are not dispatched here.
    func prepareCall(
        codeAddress: H160, transfer: Transfer, input: consuming [UInt8], gasLimit: UInt64, context: Machine.Context
    ) -> Capture<(reason: Machine.ExitReason, output: [UInt8]), TaggedRuntime> {
        // Delegation warms the target in the caller, even if depth or funds prevent entry.
        let code = authorityCode(codeAddress: codeAddress)

        // Check the parent's depth before entry: the child would run at depth + 1.
        if let depth = state.metadata.depth {
            if depth >= Self.callStackLimit {
                return .Exit((.Error(.CallTooDeep), []))
            }
        }

        if case .failure(let error) = state.enterCall(transfer: transfer) {
            return .Exit((.Error(error), []))
        }

        state.touch(address: context.targetAddress)

        let runtime = Runtime(code: code, data: input, gasLimit: gasLimit, memoryLimit: memoryLimit,
                              context: context, handler: self, hardFork: hardFork)

        return .Trap(TaggedRuntime(kind: .Call(codeAddress), inner: runtime))
    }

    /// Closes a started call and settles its gas against the transaction or the immediate parent machine.
    /// REVERT and exceptional halts both roll back the journal, but only REVERT returns unused gas.
    func exitSubstateForCall(reason: Machine.ExitReason, gas: borrowing Gas, parentGas: inout Gas) {
        if case .Success = reason {
            state.exitCommit()
        } else {
            state.exitRevert()
        }
        parentGas.recordChildGas(childGas: gas, reason: reason)
    }
}

extension Executor: InterpreterHandler {
    public func beforeOpcodeExecution(machine: Machine, opcode: Opcode?) -> Machine.ExitError? {
        // Opcode handlers already charge the frame's gasometer through Machine.gas.
        return nil
    }

    public func isCold(address: H160) -> Bool {
        return state.isCold(address)
    }

    public func warmTarget(address: H160) {
        state.metadata.accessAddress(address)
    }

    public func isCold(address: H160, index: H256) -> Bool {
        return state.isStorageCold(address: address, key: index)
    }

    public func warmTarget(address: H160, index: H256) {
        state.metadata.accessStorage(address: address, key: index)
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
