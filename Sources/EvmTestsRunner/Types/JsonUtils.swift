import PrimitiveTypes

/// A fixture value that does not follow the format of its field.
struct InvalidValue: Error {
    let reason: String
}

// MARK: - Hex strings

/// Returns the values of the hex digits after an optional `0x`.
/// Any other character is an error, including `0X`, a sign or a space.
private func hexDigits(_ value: String) throws -> [UInt8] {
    try value.utf8.dropFirst(value.hasPrefix("0x") ? 2 : 0).map { digit in
        switch digit {
        case UInt8(ascii: "0") ... UInt8(ascii: "9"): return digit - UInt8(ascii: "0")
        case UInt8(ascii: "a") ... UInt8(ascii: "f"): return digit - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A") ... UInt8(ascii: "F"): return digit - UInt8(ascii: "A") + 10
        default: throw InvalidValue(reason: "Not a hex string: \(value)")
        }
    }
}

/// Joins pairs of hex digits into bytes.
private func joinPairs(_ digits: [UInt8]) -> [UInt8] {
    stride(from: 0, to: digits.count, by: 2).map { digits[$0] << 4 | digits[$0 + 1] }
}

/// Reads 1 to 16 digits.
func u64FromHexStr(_ value: String) throws -> UInt64 {
    let digits = try hexDigits(value)
    guard (1 ... 16).contains(digits.count) else {
        throw InvalidValue(reason: "UInt64 needs 1 to 16 hex digits: \(value)")
    }
    return digits.reduce(0) { $0 << 4 | UInt64($1) }
}

/// Reads 1 to 16 digits with a value up to `0xff`.
func u8FromHexStr(_ value: String) throws -> UInt8 {
    guard let byte = try UInt8(exactly: u64FromHexStr(value)) else {
        throw InvalidValue(reason: "UInt8 is out of range: \(value)")
    }
    return byte
}

/// Reads up to 64 digits. Without digits the value is zero.
func u256FromHexStr(_ value: String) throws -> U256 {
    let digits = try hexDigits(value)
    guard digits.count <= 64 else {
        throw InvalidValue(reason: "U256 has more than 64 hex digits: \(value)")
    }
    let isOdd = !digits.count.isMultiple(of: 2)
    return U256.fromBigEndian(from: joinPairs(isOdd ? [0] + digits : digits))
}

/// Reads exactly 40 digits.
func h160FromHexStr(_ value: String) throws -> H160 {
    let bytes = try bytesFromHexStr(value)
    guard bytes.count == H160.numberBytes else {
        throw InvalidValue(reason: "H160 needs 40 hex digits: \(value)")
    }
    return H160(from: bytes)
}

/// Reads an optional address. An empty string means no address, as in `to` of a contract creation.
func h160FromHexStrOpt(_ value: String) throws -> H160? {
    try value.isEmpty ? nil : h160FromHexStr(value)
}

/// Reads exactly 64 digits.
func h256FromHexStr(_ value: String) throws -> H256 {
    let bytes = try bytesFromHexStr(value)
    guard bytes.count == H256.numberBytes else {
        throw InvalidValue(reason: "H256 needs 64 hex digits: \(value)")
    }
    return H256(from: bytes)
}

/// Reads a hash with the rules of `U256`, as fixtures may drop its leading zeros.
func h256FromU256Str(_ value: String) throws -> H256 {
    try H256(from: u256FromHexStr(value))
}

/// Reads an even number of digits. Without digits the result is empty.
func bytesFromHexStr(_ value: String) throws -> [UInt8] {
    let digits = try hexDigits(value)
    guard digits.count.isMultiple(of: 2) else {
        throw InvalidValue(reason: "Odd number of hex digits: \(value)")
    }
    return joinPairs(digits)
}

// MARK: - Objects

/// Converts the names of an object with `parse`. Two spellings of one key are an error,
/// so that neither of them silently overwrites an account or a storage slot.
func parseKeys<Key: Hashable, Value>(
    _ members: [(name: String, value: Value)],
    _ parse: (String) throws -> Key
) throws -> [Key: Value] {
    var result = [Key: Value](minimumCapacity: members.count)
    for (name, value) in members {
        let key = try parse(name)
        guard result.updateValue(value, forKey: key) == nil else {
            throw InvalidValue(reason: "Duplicate key after hex conversion: \(name)")
        }
    }
    return result
}

/// The members of an object in ascending order of names.
/// `allKeys` has no order, and an object with several errors must always report the same one.
struct OrderedObject<Value: Decodable>: Decodable {
    let members: [(name: String, value: Value)]

    init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: FieldName.self)
        members = try fields.allKeys.sorted { $0.stringValue < $1.stringValue }.map { key in
            try (key.stringValue, fields.decode(Value.self, forKey: key))
        }
    }
}

/// A field that only has to be present. Its value is not read.
struct IgnoredField: Decodable {
    init(from _: any Decoder) {}
}

/// Any name in a JSON object.
struct FieldName: CodingKey {
    let stringValue: String
    let intValue: Int? = nil

    init(stringValue: String) {
        self.stringValue = stringValue
    }

    init?(intValue _: Int) {
        nil
    }
}

extension Decoder {
    /// Opens an object that may contain only the names of `Key`.
    /// A new fixture field is then an error instead of a silent gap in the runner.
    func strictContainer<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> {
        let names = try container(keyedBy: FieldName.self).allKeys.map(\.stringValue)
        let unknown = names.filter { Key(stringValue: $0) == nil }.sorted()
        guard unknown.isEmpty else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: codingPath,
                debugDescription: "Unknown fields: \(unknown.joined(separator: ", "))"
            ))
        }
        return try container(keyedBy: type)
    }
}

extension KeyedDecodingContainer {
    /// Decodes a required field and converts it with `parse`.
    func decode<Raw: Decodable, Value>(_ parse: (Raw) throws -> Value, forKey key: Key) throws -> Value {
        let raw = try decode(Raw.self, forKey: key)
        do {
            return try parse(raw)
        } catch let error as InvalidValue {
            throw DecodingError.dataCorruptedError(forKey: key, in: self, debugDescription: error.reason)
        }
    }

    /// Decodes an optional field and converts it with `parse`. A missing field and `null` give nil.
    func decodeIfPresent<Raw: Decodable, Value>(_ parse: (Raw) throws -> Value?, forKey key: Key) throws -> Value? {
        try contains(key) && !decodeNil(forKey: key) ? decode(parse, forKey: key) : nil
    }

    /// Decodes an array of strings and converts each of them with `parse`.
    func decodeArray<Value>(_ parse: (String) throws -> Value, forKey key: Key) throws -> [Value] {
        try decode({ (values: [String]) in try values.map(parse) }, forKey: key)
    }
}
