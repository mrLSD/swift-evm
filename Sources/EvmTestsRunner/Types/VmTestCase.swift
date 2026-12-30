import PrimitiveTypes

/// A VM test: one code execution without a transaction around it.
struct VmTestCase: Decodable {
    /// Calls and creations made by the code.
    let calls: [Call]?
    let env: StateEnv
    let transaction: ExecutionTransaction
    /// Expected remaining gas. Missing, as `output` and `postState`, when the execution must fail.
    let gasLeft: U256?
    /// Expected hash of the logs.
    let logs: H256?
    /// Expected return data.
    let output: [UInt8]?
    /// Expected accounts.
    let postState: AccountsState?
    /// Accounts before the execution.
    let preState: AccountsState

    enum CodingKeys: String, CodingKey {
        case calls = "callcreates"
        case env
        case transaction = "exec"
        case gasLeft = "gas"
        case logs
        case output = "out"
        case postState = "post"
        case preState = "pre"
    }

    init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        calls = try fields.decodeIfPresent([Call].self, forKey: .calls)
        env = try fields.decode(StateEnv.self, forKey: .env)
        transaction = try fields.decode(ExecutionTransaction.self, forKey: .transaction)
        gasLeft = try fields.decodeIfPresent(u256FromHexStr, forKey: .gasLeft)
        logs = try fields.decodeIfPresent(h256FromU256Str, forKey: .logs)
        output = try fields.decodeIfPresent(bytesFromHexStr, forKey: .output)
        postState = try fields.decodeIfPresent(accountsStateFromObject, forKey: .postState)
        preState = try fields.decode(accountsStateFromObject, forKey: .preState)
    }
}

/// A call or a creation made by the executed code.
struct Call: Decodable {
    let data: [UInt8]
    /// Called account, nil for a creation.
    let destination: H160?
    let gasLimit: U256
    let value: U256

    enum CodingKeys: CodingKey {
        case data, destination, gasLimit, value
    }

    init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        data = try fields.decode(bytesFromHexStr, forKey: .data)
        destination = try fields.decodeIfPresent(h160FromHexStrOpt, forKey: .destination)
        gasLimit = try fields.decode(u256FromHexStr, forKey: .gasLimit)
        value = try fields.decode(u256FromHexStr, forKey: .value)
    }
}

/// Code to execute and its call context.
struct ExecutionTransaction: Decodable {
    /// Account whose code runs.
    let address: H160
    let sender: H160
    let code: [UInt8]
    let data: [UInt8]
    let gas: U256
    let gasPrice: U256
    let origin: H160
    let value: U256
    /// Zero when the fixture has none.
    let codeVersion: U256

    enum CodingKeys: String, CodingKey {
        case address
        case sender = "caller"
        case code, data, gas, gasPrice, origin, value, codeVersion
    }

    init(from decoder: any Decoder) throws {
        let fields = try decoder.strictContainer(keyedBy: CodingKeys.self)
        address = try fields.decode(h160FromHexStr, forKey: .address)
        sender = try fields.decode(h160FromHexStr, forKey: .sender)
        code = try fields.decode(bytesFromHexStr, forKey: .code)
        data = try fields.decode(bytesFromHexStr, forKey: .data)
        gas = try fields.decode(u256FromHexStr, forKey: .gas)
        gasPrice = try fields.decode(u256FromHexStr, forKey: .gasPrice)
        origin = try fields.decode(h160FromHexStr, forKey: .origin)
        value = try fields.decode(u256FromHexStr, forKey: .value)
        codeVersion = try fields.contains(.codeVersion) ? fields.decode(u256FromHexStr, forKey: .codeVersion) : .ZERO
    }
}
