import PrimitiveTypes

/// Supplies the execution environment and state that opcodes access through the host.
/// The machine charges gas. The handler supplies account and block data and records changes in the current frame.
public protocol InterpreterHandler {
    /// Run function before `Opcode` execution during evaluation stage in `Machine`
    func beforeOpcodeExecution(machine: Machine, opcode: Opcode?) -> Machine
        .ExitError?

    /// Checks whether an account is cold for EIP-2929 gas accounting.
    ///
    /// From Berlin onward, BALANCE and the external-code opcodes use the address's status before
    /// the access to select its price. This query leaves the journal unchanged.
    ///
    /// - Parameter address: The account addressed by the opcode.
    /// - Returns: `true` if the address is absent from the current frame's journal and every ancestor's.
    ///   Before Berlin every address is cold and opcodes use their fork's fixed access price.
    func isCold(address: H160) -> Bool
    /// Marks an account as warm in the current frame's EIP-2929 access journal.
    ///
    /// Opcodes record a cold address before charging for the access. Subsequent accesses in this
    /// frame and its children use the warm price. On commit the parent inherits the entry.
    /// Rolling back the frame drops its additions and preserves addresses warmed by its parent.
    /// Before Berlin there is no journal to update.
    ///
    /// - Parameter address: The account to mark as accessed.
    func warmTarget(address: H160)
    /// Checks the EIP-2929 access status of a persistent storage slot without warming it.
    /// From Berlin, SLOAD and SSTORE use the status of the address and key pair in this frame
    /// and its ancestors. Warming the account alone leaves its storage slots cold.
    ///
    /// - Returns: `true` if the pair is absent from the current frame's journal and every ancestor's.
    ///   Before Berlin every slot is cold and both opcodes use their fork's pricing without this status.
    func isCold(address: H160, index: H256) -> Bool
    /// Records a cold storage slot in the current frame before charging its access cost.
    /// Children inherit the entry. Commit merges it into the parent; rolling back the child drops
    /// only its own additions. Before Berlin there is no journal to update.
    func warmTarget(address: H160, index: H256)
    /// Get environmental account balance for given address.
    func balance(address: H160) -> U256
    /// Get the account's own code, including an EIP-7702 delegation indicator; empty for absent accounts.
    func code(address: H160) -> [UInt8]
    /// On forks supporting EXTCODEHASH (EIP-1052), absent and EIP-161 empty accounts return zero.
    /// A live account returns its own code hash, including the hash of an EIP-7702 delegation designation.
    func codeHash(address: H160) -> H256
    /// Read the current persistent storage value; an unset slot returns zero, including in static calls.
    func storage(address: H160, index: H256) -> H256
    /// Read the slot's value at transaction start, unchanged by subsequent writes; zero for an absent slot.
    func originalStorage(address: H160, index: H256) -> H256
    /// Record a persistent storage write in the current substate.
    func setStorage(address: H160, index: H256, value: H256)
    /// Read the current transaction's transient storage; an unset slot returns zero, including in static calls.
    func tload(address: H160, index: H256) -> U256
    /// Record a transient storage write in the current substate.
    func tstore(address: H160, index: H256, value: U256)
    /// Get environmental gas price.
    func gasPrice() -> U256
    /// Get the transaction's versioned blob hash, or nil for an out-of-range index or a transaction without blobs.
    func getBlobHash(index: UInt) -> U256?
    /// Get environmental transaction origin (sender) address.
    func origin() -> H160
    /// Get environmental transaction chain ID.
    func chainId() -> U256
    /// Get environmental transaction coinbase address.
    func coinbase() -> H160
    /// Get the canonical hash of a block within the previous 256 blocks, or `nil` when the environment has none,
    /// which ends execution with `ExitFatal.UnknownBlockHash`.
    func blockHash(number: U256) -> H256?
    /// Get the current block's Unix timestamp in seconds.
    func blockTimestamp() -> U256
    /// Get the current block's number.
    func blockNumber() -> U256
    /// Get the block difficulty used before Paris.
    func blockDifficulty() -> U256
    /// Returns the block's PREVRANDAO in big-endian order. From Paris onward, `nil` is a
    /// host failure (`Machine.ExitFatal.MissingBlockRandomness`). Earlier forks read difficulty.
    func blockRandomness() -> H256?
    /// Get the gas limit of the current block.
    func blockGasLimit() -> U256
    /// Get the current block's base fee per gas in wei.
    func blockBaseFeePerGas() -> U256
    /// Get the current block's base fee per blob gas in wei, or nil when unavailable (read as zero).
    func blobBaseFee() -> U128?
    /// Whether the current call forbids state changes.
    func isStatic() -> Bool
    /// Append an EVM log to the current substate.
    func log(address: H160, topics: [H256], data: [UInt8])
}
