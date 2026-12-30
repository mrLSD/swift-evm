import PrimitiveTypes

/// Transaction of a state test. `PostStateIndexes` selects one of its `data`, `gasLimit` and `value`.
struct Transaction: Decodable {
    let txType: UInt8?
    /// Missing in older fixtures and in some legacy transactions.
    let chainId: U256?
    let data: [[UInt8]]
    let gasLimit: [U256]
    let gasPrice: U256?
    let nonce: U256
    /// Key of the sender. Missing when the signature is invalid on purpose.
    let secretKey: H256?
    let sender: H160?
    /// Called account, nil for a contract creation.
    let to: H160?
    let value: [U256]
    /// EIP-1559 fees.
    let maxFeePerGas: U256?
    let maxPriorityFeePerGas: U256?
    let initCodes: [UInt8]?
    /// EIP-2930 access lists by the index of `data`. A variant may have none.
    let accessLists: [[AccessListTuple]?]
    /// EIP-4844 blobs.
    let blobVersionedHashes: [U256]
    let maxFeePerBlobGas: U256?
    /// EIP-7702 authorizations.
    let authorizationList: [AuthorizationItem]?

    enum CodingKeys: String, CodingKey {
        case txType = "type"
        case chainId, data, gasLimit, gasPrice, nonce, secretKey, sender, to, value
        case maxFeePerGas, maxPriorityFeePerGas
        case initCodes = "initcodes"
        case accessLists, blobVersionedHashes, maxFeePerBlobGas, authorizationList
    }

    init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        txType = try fields.decodeIfPresent(u8FromHexStr, forKey: .txType)
        chainId = try fields.decodeIfPresent(u256FromHexStr, forKey: .chainId)
        data = try fields.decodeArray(bytesFromHexStr, forKey: .data)
        gasLimit = try fields.decodeArray(u256FromHexStr, forKey: .gasLimit)
        gasPrice = try fields.decodeIfPresent(u256FromHexStr, forKey: .gasPrice)
        nonce = try fields.decode(u256FromHexStr, forKey: .nonce)
        secretKey = try fields.decodeIfPresent(h256FromU256Str, forKey: .secretKey)
        sender = try fields.decodeIfPresent(h160FromHexStrOpt, forKey: .sender)
        to = try fields.decodeIfPresent(h160FromHexStrOpt, forKey: .to)
        value = try fields.decodeArray(u256FromHexStr, forKey: .value)
        maxFeePerGas = try fields.decodeIfPresent(u256FromHexStr, forKey: .maxFeePerGas)
        maxPriorityFeePerGas = try fields.decodeIfPresent(u256FromHexStr, forKey: .maxPriorityFeePerGas)
        initCodes = try fields.decodeIfPresent(bytesFromHexStr, forKey: .initCodes)
        accessLists = try fields.contains(.accessLists)
            ? fields.decode([[AccessListTuple]?].self, forKey: .accessLists)
            : []
        blobVersionedHashes = try fields.contains(.blobVersionedHashes)
            ? fields.decodeArray(u256FromHexStr, forKey: .blobVersionedHashes)
            : []
        maxFeePerBlobGas = try fields.decodeIfPresent(u256FromHexStr, forKey: .maxFeePerBlobGas)
        authorizationList = try fields.decodeIfPresent([AuthorizationItem].self, forKey: .authorizationList)
    }
}

/// An account of an access list and the storage keys warmed with it.
struct AccessListTuple: Decodable {
    let address: H160
    let storageKeys: [H256]

    enum CodingKeys: CodingKey {
        case address, storageKeys
    }

    init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        address = try fields.decode(h160FromHexStr, forKey: .address)
        storageKeys = try fields.decodeArray(h256FromHexStr, forKey: .storageKeys)
    }
}

/// A signed EIP-7702 authorization.
struct AuthorizationItem: Decodable {
    let chainId: U256
    /// Contract whose code the signer delegates to.
    let address: H160
    let nonce: U256
    let r: U256
    let s: U256
    /// Parity of the signature.
    let v: U256
    /// Account that signed the authorization.
    let signer: H160?

    enum CodingKeys: CodingKey {
        case chainId, address, nonce, r, s, v, signer
    }

    init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        chainId = try fields.decode(u256FromHexStr, forKey: .chainId)
        address = try fields.decode(h160FromHexStr, forKey: .address)
        nonce = try fields.decode(u256FromHexStr, forKey: .nonce)
        r = try fields.decode(u256FromHexStr, forKey: .r)
        s = try fields.decode(u256FromHexStr, forKey: .s)
        v = try fields.decode(u256FromHexStr, forKey: .v)
        signer = try fields.decodeIfPresent(h160FromHexStrOpt, forKey: .signer)
    }
}
