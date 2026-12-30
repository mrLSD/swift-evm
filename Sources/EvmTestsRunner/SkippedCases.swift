import Foundation

/// State fixtures left out of a run.
struct SkippedCases {
    private static let always = [
        // `0x:bigint 0x1…1` as a value: not a hex string and more than 256 bits.
        // https://github.com/ethereum/tests/issues/971
        "stTransactionTest/ValueOverflow",
        "stTransactionTest/ValueOverflowParis",
        // A precompile cannot touch storage. The tests cover London and the forks before it.
        "stRevertTest/RevertPrecompiledTouch",
        "stRevertTest/RevertPrecompiledTouch_storage",
        // Only older releases than the pinned one have the EIP-7702 cases below.
        // Malformed `s` and `r` of an authorization.
        "eip7702_set_code_tx/set_code_txs/invalid_tx_invalid_auth_signature",
        // Malformed `chain_id` of an authorization.
        "eip7702_set_code_tx/set_code_txs/tx_validity_nonce",
        // The state root of an account with storage does not match.
        "eip7702_set_code_tx/set_code_txs/set_code_to_non_empty_storage"
    ]

    /// These tests take a long time.
    private static let slow = [
        "stTimeConsuming/static_Call50000_sha256",
        "vmPerformance/loopMul",
        "stTimeConsuming/CALLBlake2f_MaxRounds"
    ]

    /// Skips nothing.
    static let none = SkippedCases(cases: [])

    private let cases: [String]

    private init(cases: [String]) {
        self.cases = cases
    }

    init(enableSlowTests: Bool) {
        self.init(cases: enableSlowTests ? Self.always : Self.always + Self.slow)
    }

    /// Checks whether consecutive components of `path`, without its extension, form a skipped case.
    func contains(_ path: String) -> Bool {
        let components = NSString(string: path).deletingPathExtension.split(separator: "/").filter { $0 != "." }
        let normalizedPath = "/\(components.joined(separator: "/"))/"
        return cases.contains { normalizedPath.contains("/\($0)/") }
    }
}
