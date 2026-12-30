import PrimitiveTypes

/// A state test: a transaction in several variants and its expected results by fork.
struct StateTestCase: Decodable {
    /// Block that contains the transaction.
    let env: StateEnv
    /// Accounts before the transaction.
    let preState: AccountsState
    /// Expected results by the fork label of the fixture, in activation order.
    let postStates: [PostStateGroup]
    let config: StateTestConfig
    let transaction: Transaction
    /// Expected return data.
    let out: [UInt8]?
    let info: Info

    enum CodingKeys: String, CodingKey {
        case env
        case preState = "pre"
        case postStates = "post"
        case config, transaction, out
        case info = "_info"
    }

    init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        env = try fields.decode(StateEnv.self, forKey: .env)
        preState = try fields.decode(accountsStateFromObject, forKey: .preState)
        let transaction = try fields.decode(Transaction.self, forKey: .transaction)
        self.transaction = transaction
        postStates = try fields.decode({ try postStatesFromObject($0, transaction: transaction) }, forKey: .postStates)
        config = try fields.contains(.config) ? fields.decode(StateTestConfig.self, forKey: .config) : StateTestConfig()
        out = try fields.decodeIfPresent(bytesFromHexStr, forKey: .out)
        info = try fields.decode(Info.self, forKey: .info)
    }
}

/// Expected results under one fork label. Two labels can stand for one `Spec` with different results,
/// as `Constantinople` and `ConstantinopleFix` do.
struct PostStateGroup {
    let name: String
    let spec: Spec
    /// One result for each variant of the transaction.
    let states: [PostState]
}

/// Groups the expected results by fork label and checks the indexes of every variant,
/// including those on forks that are not run.
private func postStatesFromObject(_ postStates: OrderedObject<[PostState]>, transaction: Transaction) throws -> [PostStateGroup] {
    let groups = try postStates.members.map { name, states in
        try PostStateGroup(name: name, spec: Spec.fromStr(name), states: states)
    }.sorted { ($0.spec, $0.name) < ($1.spec, $1.name) }

    for group in groups {
        for (position, state) in group.states.enumerated() {
            let indexes = state.indexes
            guard indexes.data < UInt(transaction.data.count) else {
                throw InvalidValue(reason: "\(group.name)[\(position)].indexes.data = \(indexes.data) is outside transaction.data")
            }
            guard indexes.gas < UInt(transaction.gasLimit.count) else {
                throw InvalidValue(reason: "\(group.name)[\(position)].indexes.gas = \(indexes.gas) is outside transaction.gasLimit")
            }
            guard indexes.value < UInt(transaction.value.count) else {
                throw InvalidValue(reason: "\(group.name)[\(position)].indexes.value = \(indexes.value) is outside transaction.value")
            }
        }
    }
    return groups
}

/// Chain configuration. Older fixtures have none and assume chain id 1.
struct StateTestConfig: Decodable {
    /// Chain id of the network. A transaction signed for another one is invalid.
    private(set) var chainId = U256(from: 1)

    enum CodingKeys: String, CodingKey {
        case chainId = "chainid"
    }

    init() {}

    init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        if fields.contains(.chainId) {
            chainId = try fields.decode(u256FromHexStr, forKey: .chainId)
        }
    }
}

/// Block environment of a test.
struct StateEnv: Decodable {
    let blockDifficulty: U256
    let blockCoinbase: H160
    let blockGasLimit: U256
    let blockNumber: U256
    let blockTimestamp: U256
    /// Base fee from EIP-1559, zero for older blocks.
    let blockBaseFeePerGas: U256
    /// Randomness of the block since the Merge.
    let random: H256?
    /// Blob gas from EIP-4844. The parent values define the excess when the current one is missing.
    let parentBlobGasUsed: UInt64?
    let parentExcessBlobGas: UInt64?
    let currentExcessBlobGas: UInt64?

    enum CodingKeys: String, CodingKey {
        case blockDifficulty = "currentDifficulty"
        case blockCoinbase = "currentCoinbase"
        case blockGasLimit = "currentGasLimit"
        case blockNumber = "currentNumber"
        case blockTimestamp = "currentTimestamp"
        case blockBaseFeePerGas = "currentBaseFee"
        case random = "currentRandom"
        case parentBlobGasUsed, parentExcessBlobGas, currentExcessBlobGas
    }

    init(from decoder: any Decoder) throws {
        let fields = try decoder.strictContainer(keyedBy: CodingKeys.self)
        blockDifficulty = try fields.decode(u256FromHexStr, forKey: .blockDifficulty)
        blockCoinbase = try fields.decode(h160FromHexStr, forKey: .blockCoinbase)
        blockGasLimit = try fields.decode(u256FromHexStr, forKey: .blockGasLimit)
        blockNumber = try fields.decode(u256FromHexStr, forKey: .blockNumber)
        blockTimestamp = try fields.decode(u256FromHexStr, forKey: .blockTimestamp)
        blockBaseFeePerGas = try fields.contains(.blockBaseFeePerGas)
            ? fields.decode(u256FromHexStr, forKey: .blockBaseFeePerGas)
            : .ZERO
        random = try fields.decodeIfPresent(h256FromU256Str, forKey: .random)
        parentBlobGasUsed = try fields.decodeIfPresent(u64FromHexStr, forKey: .parentBlobGasUsed)
        parentExcessBlobGas = try fields.decodeIfPresent(u64FromHexStr, forKey: .parentExcessBlobGas)
        currentExcessBlobGas = try fields.decodeIfPresent(u64FromHexStr, forKey: .currentExcessBlobGas)
    }
}

/// Expected result of one variant of the transaction.
struct PostState: Decodable {
    /// Expected state root.
    let hash: H256
    /// Expected hash of the logs.
    let logs: H256
    let indexes: PostStateIndexes
    /// Reason for which the transaction must be rejected.
    let expectException: String?
    /// Signed transaction.
    let txBytes: [UInt8]
    /// Expected accounts, spelled `state` or `postState` by different generators.
    let state: AccountsState?
    let postState: AccountsState?
    let receipt: Receipt?

    enum CodingKeys: String, CodingKey {
        case hash, logs, indexes, expectException
        case txBytes = "txbytes"
        case state, postState, receipt
    }

    init(from decoder: any Decoder) throws {
        let fields = try decoder.strictContainer(keyedBy: CodingKeys.self)
        hash = try fields.decode(h256FromU256Str, forKey: .hash)
        logs = try fields.decode(h256FromU256Str, forKey: .logs)
        indexes = try fields.decode(PostStateIndexes.self, forKey: .indexes)
        expectException = try fields.decodeIfPresent(String.self, forKey: .expectException)
        txBytes = try fields.decode(bytesFromHexStr, forKey: .txBytes)
        state = try fields.decodeIfPresent(accountsStateFromObject, forKey: .state)
        postState = try fields.decodeIfPresent(accountsStateFromObject, forKey: .postState)
        receipt = try fields.decodeIfPresent(Receipt.self, forKey: .receipt)
    }
}

/// Variant of the transaction: positions in its `data`, `gasLimit` and `value`.
struct PostStateIndexes: Decodable {
    let data: UInt
    let gas: UInt
    let value: UInt

    enum CodingKeys: CodingKey {
        case data, gas, value
    }

    init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        data = try fields.decode(indexFromNumber, forKey: .data)
        gas = try fields.decode(indexFromNumber, forKey: .gas)
        value = try fields.decode(indexFromNumber, forKey: .value)
    }
}

/// Reads an index as `Double`. For a number that is not a `UInt`, `JSONDecoder` would report
/// malformed JSON and would not name the field.
private func indexFromNumber(_ number: Double) throws -> UInt {
    guard let index = UInt(exactly: number) else {
        throw InvalidValue(reason: "Not an array index: \(number)")
    }
    return index
}
