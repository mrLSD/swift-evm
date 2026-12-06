import PrimitiveTypes

/// Tracks EIP-2929 storage slot accesses for SLOAD and SSTORE.
///
/// Each entry identifies a slot by its account address and storage key. Account address warmth
/// is tracked separately by the machine's handler.
public final class ExecutionState {
    struct StorageKey: Hashable {
        let address: H160
        let key: H256
    }

    /// Enclosing slot-access state, if supplied. Its warm slots are visible to lookups in this state.
    var parent: ExecutionState?
    /// Slots recorded in this state. Looking up an inherited slot leaves this set unchanged.
    private(set) var accessedStorage: Set<StorageKey> = []

    /// Checks whether the slot is cold in this state and every linked parent.
    ///
    /// - Returns: `true` if the address and key pair has no recorded access.
    ///   A warm account can still have cold storage slots.
    func isCold(address: H160, index: H256) -> Bool {
        if self.accessedStorage.contains(StorageKey(address: address, key: index)) {
            return false
        } else {
            return self.parent?.isCold(address: address, index: index) ?? true
        }
    }

    /// Records a storage slot access in this state. Other keys at the same address retain their own access status.
    ///
    /// - Parameter isCold: Pass the preceding lookup result to skip a local entry for an already warm slot.
    func warm(address: H160, index: H256, isCold: Bool = true) {
        if isCold {
            self.accessedStorage.insert(StorageKey(address: address, key: index))
        }
    }
}
