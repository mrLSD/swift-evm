import PrimitiveTypes

/// Accounts of a fixture by address.
typealias AccountsState = [H160: StateAccount]

/// Reads the accounts of `pre`, `post`, `state` and `postState`.
func accountsStateFromObject(_ accounts: OrderedObject<StateAccount>) throws -> AccountsState {
    try parseKeys(accounts.members, h160FromHexStr)
}

/// Account state in a fixture.
struct StateAccount: Decodable {
    let nonce: U256
    let balance: U256
    let code: [UInt8]?
    /// Slots as written in the fixture, including those with a zero value.
    let storage: [H256: H256]

    enum CodingKeys: CodingKey {
        case nonce, balance, code, storage
    }

    init(from decoder: any Decoder) throws {
        let fields = try decoder.strictContainer(keyedBy: CodingKeys.self)
        nonce = try fields.decode(u256FromHexStr, forKey: .nonce)
        balance = try fields.decode(u256FromHexStr, forKey: .balance)
        code = try fields.decodeIfPresent(bytesFromHexStr, forKey: .code)
        storage = try fields.contains(.storage) ? fields.decode(storageFromObject, forKey: .storage) : [:]
    }
}

/// Reads storage slots, whose keys and values are not padded to 32 bytes.
private func storageFromObject(_ storage: OrderedObject<String>) throws -> [H256: H256] {
    try parseKeys(storage.members.map { try ($0.name, h256FromU256Str($0.value)) }, h256FromU256Str)
}
