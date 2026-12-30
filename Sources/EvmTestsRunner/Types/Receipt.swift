import PrimitiveTypes

/// Expected receipt of an executed transaction.
struct Receipt: Decodable {
    /// True when the transaction succeeded. Receipts before Byzantium have no status.
    let status: Bool?
    /// Gas used by the transaction, the only one in a state test.
    let cumulativeGasUsed: UInt64
    let logs: [ReceiptLog]

    /// The names without a property are not verified. `postState` replaces the status before Byzantium,
    /// and the others repeat data of the test.
    enum CodingKeys: String, CodingKey {
        case status, postState, cumulativeGasUsed, logs, bloom, rlp, transactionHash
        case txType = "type"
    }

    init(from decoder: any Decoder) throws {
        let fields = try decoder.strictContainer(keyedBy: CodingKeys.self)
        status = try fields.decodeIfPresent(Bool.self, forKey: .status)
        cumulativeGasUsed = try fields.decode(u64FromHexStr, forKey: .cumulativeGasUsed)
        logs = try fields.decode([ReceiptLog].self, forKey: .logs)

        for derived in [CodingKeys.bloom, .rlp, .transactionHash, .txType] {
            _ = try fields.decode(IgnoredField.self, forKey: derived)
        }
    }
}

/// A log entry of a receipt.
struct ReceiptLog: Decodable {
    /// Contract that emitted the log.
    let address: H160
    let topics: [H256]
    let data: [UInt8]

    enum CodingKeys: CodingKey {
        case address, topics, data
    }

    init(from decoder: any Decoder) throws {
        let fields = try decoder.strictContainer(keyedBy: CodingKeys.self)
        address = try fields.decode(h160FromHexStr, forKey: .address)
        topics = try fields.decodeArray(h256FromU256Str, forKey: .topics)
        data = try fields.decode(bytesFromHexStr, forKey: .data)
    }
}
