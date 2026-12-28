import PrimitiveTypes

/// Interpreter backend. Provides necessary information for `Machine` to execute `Opcode`.
public protocol Backend {
    /// Get environmental gas price.
    func gasPrice() -> U256
    /// Get environmental transaction origin.
    func origin() -> H160
    /// The canonical hash of block `number`, or `nil` when the environment has none. `BLOCKHASH` asks only for
    /// the 256 blocks before the current one, where a missing hash aborts execution.
    func blockHash(number: U256) -> H256?
    /// Environmental block number.
    func blockNumber() -> U256
    /// Environmental coinbase.
    func blockCoinbase() -> H160
    /// Environmental block timestamp.
    func blockTimestamp() -> U256
    /// Environmental block difficulty.
    func blockDifficulty() -> U256
    /// Returns the block's PREVRANDAO in big-endian order (EIP-4399).
    /// Required from Paris onward, including when the value is zero. Returning `nil` for
    /// a PREVRANDAO request aborts execution with `Machine.ExitFatal.MissingBlockRandomness`.
    func blockRandomness() -> H256?
    /// Environmental block gas limit.
    func blockGasLimit() -> U256
    /// Environmental block base fee.
    func blockBaseFeePerGas() -> U256
    /// Environmental chain ID.
    func chainId() -> U256

    /// Whether the account is present in the backend state, including an EIP-161 empty account.
    /// A nonzero balance or nonce, or nonempty code, implies presence. An absent account has
    /// zero balance and nonce, empty code, and the raw code hash `KECCAK_EMPTY`.
    func exists(address: H160) -> Bool
    /// Get basic account information.
    func basic(address: H160) -> BasicAccount
    /// Get account code.
    func code(address: H160) -> [UInt8]
    /// Get the account's own code hash: `keccak256` of `code(address:)`. Return the constant `KECCAK_EMPTY`
    /// directly for empty code and absent accounts. Serve contract hashes from stored or cached data.
    ///
    /// - NOTE: For a missing account, always return `KECCAK_EMPTY`. Never return `H256.ZERO` to indicate absence.
    ///   `MemoryState` caches the returned hash for the transaction. With only a zero hash cached,
    ///   `MemoryState.hasCode` returns `true` and `MemoryState.isEmpty` returns `false` for the missing account.
    ///   If the account later receives funds and still has no code, `EXTCODEHASH` returns the cached zero
    ///   instead of the required `KECCAK_EMPTY`.
    func codeHash(address: H160) -> H256
    /// Whether the account has code, that is `codeHash(address:) != KECCAK_EMPTY`; `false` for absent accounts.
    /// Answer it from the account record or the code key without loading or hashing code.
    func hasCode(address: H160) -> Bool
    /// Get storage value of address at index.
    func storage(address: H160, index: H256) -> H256
    /// Check if the storage of the address is empty.
    func isEmptyStorage(address: H160) -> Bool
    /// Returns the slot's value at transaction start for SSTORE gas and refunds (EIP-2200).
    /// An absent slot has value zero. A transaction-entry snapshot can use `storage(address:index:)`.
    /// A backend that tracks writes must preserve the original value across those writes.
    func originalStorage(address: H160, index: H256) -> H256
    /// CANCUN hard fork
    /// [EIP-4844]: Shard Blob Transactions
    /// [EIP-7516]: BLOBBASEFEE instruction
    func blobGasPrice() -> U128
    /// Get `blob_hash` from `blob_versioned_hashes` by index, or nil for an index outside the list.
    /// The contract chooses the index, so any value up to `UInt.max` can arrive. Compare it with the number of hashes
    /// before converting it to `Int`: the conversion traps above `Int.max`.
    /// [EIP-4844]: BLOBHASH - https://eips.ethereum.org/EIPS/eip-4844#opcode-to-get-versioned-hashes
    func getBlobHash(index: UInt) -> U256?
}
