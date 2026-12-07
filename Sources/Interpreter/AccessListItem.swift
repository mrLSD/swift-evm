import PrimitiveTypes

/// One entry of a transaction's access list (EIP-2930): an account and the storage keys warmed with it.
/// The entry is stored as given: keys are neither deduplicated nor reordered.
public struct AccessListItem: Equatable, Sendable {
    /// The account that starts the transaction warm.
    public let address: H160
    /// The storage keys of `address` that start the transaction warm.
    public let storageKeys: [H256]

    /// Creates an access-list entry for `address` with its `storageKeys`.
    public init(address: H160, storageKeys: [H256]) {
        self.address = address
        self.storageKeys = storageKeys
    }
}
