import PrimitiveTypes

/// Represents the state of gas during execution.
public struct Gas: Equatable, Sendable {
    /// The initial gas limit. This is constant throughout execution.
    let limit: UInt64
    var memoryGas: MemoryGas = .init()
    /// The remaining gas.
    private(set) var remaining: UInt64
    /// Refunded gas. This is used only at the end of execution.
    private(set) var refunded: Int64
    /// EIP-7623 minimum gas payable after refunds. Only the transaction's root meter records it.
    /// Before Prague and in every child frame the floor is zero.
    private(set) var floorGas: UInt64 = 0
    /// Returns the total amount of gas spent.
    @inline(__always)
    var spent: UInt64 {
        self.limit - self.remaining
    }

    /// Creates a new `Gas` struct with the given gas limit.
    init(limit: UInt64) {
        self.limit = limit
        self.remaining = limit
        self.refunded = 0
    }

    /// Creates a new `Gas` struct with the given gas limit, but without any gas remaining.
    init(withoutRemain limit: UInt64) {
        self.limit = limit
        self.remaining = 0
        self.refunded = 0
    }

    /// Records a top-level transaction before execution. The intrinsic gas alone comes out of
    /// the execution budget. From Prague the original limit must also cover the calldata floor,
    /// which applies at settlement after refunds (EIP-7623).
    ///
    /// - Returns: `.failure(.OutOfGas)` if either check fails, leaving the entire meter unchanged.
    mutating func recordTransaction(cost: TransactionCost, hardFork: HardFork) -> Result<Void, Machine.ExitError> {
        let (intrinsic, floor) = GasCost.intrinsicGasAndGasFloor(cost: cost, hardFork: hardFork)
        // Check both bounds before changing the balance or recording the floor.
        guard self.remaining >= intrinsic && self.limit >= floor else {
            return .failure(.OutOfGas)
        }
        self.floorGas = floor
        self.remaining -= intrinsic
        return .success(())
    }

    /// Credits the EIP-7702 refund for accepted entries whose authority was nonempty before each update.
    /// Each such entry refunds the difference between the upfront charge and the authorization's base cost.
    /// This adds to the transaction refund counter without changing the gas available for execution.
    /// The credit fits in `Int64`: each entry refunds at most half its upfront charge against the `UInt64` gas limit.
    /// A count whose credit does not fit traps instead of turning into a negative refund.
    mutating func recordAuthorityRefund(refundedAccounts: UInt64) {
        let refundPerAccount = GasConstant.GAS_PER_EMPTY_ACCOUNT_COST - GasConstant.GAS_PER_AUTH_BASE_COST
        recordRefund(refund: Int64(refundedAccounts * refundPerAccount))
    }

    /// A frame can reverse a storage refund earned by its parent, so the delta is signed.
    @inline(__always)
    mutating func recordRefund(refund: Int64) {
        self.refunded += refund
    }

    /// Reserves the execution gas budget for a top-level call.
    ///
    /// Caps the requested limit at the remaining gas and deducts the reserved amount from the
    /// transaction's gasometer, preventing the same gas from being allocated to another call.
    /// The returned budget initializes the child's gasometer. The EIP-150 63/64 cap and the
    /// value-transfer stipend do not apply to this top-level reservation.
    /// A zero request or an empty gasometer returns zero without changing the remaining gas.
    ///
    /// - Parameter targetGas: The requested gas limit for the call.
    /// - Returns: The smaller of `targetGas` and the gas remaining before the reservation.
    mutating func calcGasLimitAndRecord(targetGas: UInt64) -> UInt64 {
        let gasLimit = min(targetGas, remaining)
        // The reservation cannot exceed the remaining gas, so the charge cannot fail.
        _ = recordCost(cost: gasLimit)
        return gasLimit
    }

    /// Returns a call's unused budget, including any unspent value-transfer stipend.
    ///
    /// - Precondition: Return each budget at most once, to the meter that paid for it.
    ///   The payer has already spent the forwarded gas and, for a value transfer, a charge larger
    ///   than the stipend. Thus `amount <= limit - remaining`, so the sum stays within the gas limit.
    ///   The payer's own memory expansion cost is not part of the budget and remains spent.
    ///
    /// The addition traps on `UInt64` overflow but does not check the gas limit. A limit check could
    /// not prove that a budget is returned only once, because a repeated return may still fit in the
    /// gas already spent. Clamping to `limit` could hide that error, and failing with `OutOfGas` would
    /// make it look like an ordinary execution result.
    @inline(__always)
    mutating func returnGas(remaining amount: UInt64) {
        remaining += amount
    }

    /// Settle a started child once. REVERT gives back gas, but rolls back the signed refund
    /// along with the child's writes. An exceptional halt burns the entire frame budget.
    mutating func recordChildGas(childGas child: borrowing Gas, reason: Machine.ExitReason) {
        switch reason {
        case .Success:
            returnGas(remaining: child.remaining)
            recordRefund(refund: child.refunded)
        case .Revert:
            returnGas(remaining: child.remaining)
        case .Error, .Fatal:
            break
        }
    }

    /// Sets the final refund based on the provided `isLondon` flag - London hard fork flag.
    ///
    /// This method adjusts the `refunded` property by taking the minimum of the current refunded amount
    /// and the spent amount divided by a quotient that depends on whether the London rules apply.
    ///
    /// - Parameter isLondon: A Boolean indicating whether London hard fork.
    mutating func setFinalRefund(isLondon: Bool) {
        let maxRefundQuotient: UInt64 = isLondon ? 5 : 2
        // Check UInt64 bounds to avoid overflow
        self.refunded = self.refunded < 0 ? 0 : Int64(min(UInt64(self.refunded), self.spent / maxRefundQuotient))
    }

    /// Records the gas cost by subtracting the given cost from the remaining gas.
    /// Returns `Overflow` status for the gas limit is exceeded.
    ///
    /// - Parameter cost: The cost to subtract.
    /// - Returns: `true` if the subtraction was successful without underflow, `false` otherwise.
    @inline(__always)
    mutating func recordCost(cost: UInt64) -> Bool {
        let (newRemaining, overflow) = self.remaining.subtractingReportingOverflow(cost)
        let success = !overflow
        if success {
            self.remaining = newRemaining
        }
        return success
    }
}

/// Memory gas data
struct MemoryGas: Equatable {
    /// Number of words in memory. Used for memory resize gas calculation
    var numWords: Int = 0
    /// Memory gas cost
    var gasCost: UInt64 = 0

    /// Represents the result status of a memory gas resize operation.
    ///
    /// - Unchanged: Indicates that the memory size did not change, hence no additional gas cost was incurred.
    /// - Resized(UInt64): Indicates that the memory was resized, with the associated UInt64 representing the additional gas cost.
    enum MemoryGasStatus: Equatable {
        case Unchanged
        case Resized(UInt64)
    }

    /// Resizes the memory to a new end position and calculates the additional gas cost required.
    ///
    /// It then subtracts the current gas cost from the new gas cost to determine the additional cost.
    /// If any of the calculations overflow, the function returns a failure with an `.OutOfGas` error.
    ///
    /// - Parameters:
    ///   - end: The new end address of the memory.
    ///   - length: The current length of the memory.
    /// - Returns: A `Result` containing:
    ///   - `UInt64`: The additional gas cost if the operation is successful.
    ///   - `Machine.ExitError`: `.OutOfGas` error if an overflow occurs during the calculation.
    mutating func resize(end: Int, length: Int) -> Result<MemoryGasStatus, Machine.ExitError> {
        let (newSize, overflow) = end.addingReportingOverflow(length)
        guard !overflow else {
            return .failure(.OutOfGas)
        }

        let numWords = Memory.numWords(newSize)
        guard numWords > self.numWords else {
            return .success(.Unchanged)
        }

        let (newGasCost, overflow1) = GasCost.memoryGas(numWords: numWords)
        if overflow1 {
            return .failure(.OutOfGas)
        }

        // Set numWords only after all checks passed
        self.numWords = numWords

        // As we checked `numWords`, subtraction can't overflow
        let cost = newGasCost - self.gasCost
        self.gasCost = newGasCost

        return .success(.Resized(cost))
    }
}

/// Gas constants for record gas cost calculation
enum GasConstant {
    /// Base gas cost for basic operations.
    static let BASE: UInt64 = 2
    /// Gas cost for very low-cost operations.
    static let VERYLOW: UInt64 = 3
    /// Gas cost for low-cost operations.
    static let LOW: UInt64 = 5
    /// Gas cost for medium-cost operations.
    static let MID: UInt64 = 8
    /// Gas cost for high-cost operations.
    static let HIGH: UInt64 = 10
    /// Gas cost for BLOCKHASH instruction.
    static let BLOCKHASH: UInt64 = 20
    static let JUMPDEST: UInt64 = 1
    /// Base gas cost for EXP instruction.
    static let EXP: UInt64 = 10
    /// Gas cost per word for memory operations.
    static let MEMORY: UInt64 = 3
    /// Gas cost per word for copy operations.
    static let COPY: UInt64 = 3
    static let COLD_ACCOUNT_ACCESS_COST: UInt64 = 2600
    static let COLD_SLOAD_COST: UInt64 = 2100
    static let WARM_STORAGE_READ_COST: UInt64 = 100
    static let SSTORE_SET: UInt64 = 20000
    static let SSTORE_RESET: UInt64 = 5000
    static let SSTORE_CLEARS: Int64 = 15000
    static let CALL_STIPEND: UInt64 = 2300
    /// Gas paid for a message-call transaction. Also the base of the EIP-7623 calldata floor.
    static let GAS_TRANSACTION_CALL: UInt64 = 21000
    /// Base gas for a contract-creation transaction from Homestead (EIP-2).
    static let GAS_TRANSACTION_CREATE: UInt64 = 53000
    /// Gas per started 32-byte word of initcode from Shanghai (EIP-3860).
    static let INITCODE_WORD: UInt64 = 2
    /// Gas cost per zero byte of transaction data.
    static let GAS_TRANSACTION_ZERO_DATA: UInt64 = 4
    /// Gas cost per address in an EIP-2930 access list.
    static let GAS_ACCESS_LIST_ADDRESS: UInt64 = 2400
    /// Gas cost per storage key in an EIP-2930 access list.
    static let GAS_ACCESS_LIST_STORAGE_KEY: UInt64 = 1900
    /// Upfront gas cost per EIP-7702 authorization list entry.
    static let GAS_PER_EMPTY_ACCOUNT_COST: UInt64 = 25000
    /// Base cost retained for an accepted EIP-7702 authorization whose authority was nonempty.
    static let GAS_PER_AUTH_BASE_COST: UInt64 = 12500
    /// EIP-7623 floor gas cost per calldata token.
    static let TOTAL_COST_FLOOR_PER_TOKEN: UInt64 = 10
    /// Base gas cost for KECCAK256 instruction.
    static let KECCAK256: UInt64 = 30
    /// Gas cost per word for KECCAK256 instruction.
    static let KECCAK256WORD: UInt64 = 6
    /// Base gas cost for LOG instructions.
    static let LOG: UInt64 = 375
    /// Gas cost per byte of log data.
    static let LOGDATA: UInt64 = 8
    /// Gas cost per log topic.
    static let LOGTOPIC: UInt64 = 375
}

/// Inputs to intrinsic gas pricing, collected independently of the hard fork.
/// Each access-list entry and each occurrence of a storage key contributes to the counts.
enum TransactionCost: Equatable {
    /// A message call carries the full authorization count, including entries later skipped by EIP-7702.
    case Call(
        zeroDataLen: UInt64,
        nonZeroDataLen: UInt64,
        accessListAddressLen: UInt64,
        accessListStorageLen: UInt64,
        authorizationCount: UInt64
    )
    /// A creation carries the EIP-3860 word charge for its initcode. It has no authorization list.
    case Create(
        zeroDataLen: UInt64,
        nonZeroDataLen: UInt64,
        accessListAddressLen: UInt64,
        accessListStorageLen: UInt64,
        initCodeCost: UInt64
    )
}

/// Gas cost calculations
enum GasCost {
    /// Collects the byte counts, access-list lengths and authorization count for a message call.
    /// Count all authorizations before signature, code and nonce checks can skip any of them.
    static func callTransactionCost(data: [UInt8], accessList: [AccessListItem], authorizationCount: UInt64) -> TransactionCost {
        let zeroDataLen = UInt64(data.count { $0 == 0 })
        let nonZeroDataLen = UInt64(data.count) - zeroDataLen
        let (addresses, storageKeys) = self.countAccessList(accessList)
        return .Call(
            zeroDataLen: zeroDataLen,
            nonZeroDataLen: nonZeroDataLen,
            accessListAddressLen: addresses,
            accessListStorageLen: storageKeys,
            authorizationCount: authorizationCount
        )
    }

    /// Collects byte and access-list counts for a creation transaction, plus the initcode word charge.
    /// The pricing step decides whether the fork applies that charge.
    static func createTransactionCost(data: [UInt8], accessList: [AccessListItem]) -> TransactionCost {
        let zeroDataLen = UInt64(data.count { $0 == 0 })
        let nonZeroDataLen = UInt64(data.count) - zeroDataLen
        let (addresses,
             storageKeys) = self.countAccessList(accessList)
        return .Create(
            zeroDataLen: zeroDataLen,
            nonZeroDataLen: nonZeroDataLen,
            accessListAddressLen: addresses,
            accessListStorageLen: storageKeys,
            initCodeCost: self.initCodeCost(data: data)
        )
    }

    /// EIP-3860 charges two gas per 32-byte word of initcode, rounding a partial word up.
    /// The transaction entry point checks the initcode size limit separately.
    static func initCodeCost(data: [UInt8]) -> UInt64 {
        GasConstant.INITCODE_WORD * UInt64(Memory.numWords(data.count))
    }

    /// EIP-2930 prices the list as supplied, including duplicates that collapse in the access journal.
    private static func countAccessList(_ accessList: [AccessListItem]) -> (addresses: UInt64, storageKeys: UInt64) {
        let storageKeys = accessList.reduce(UInt64(0)) { $0 + UInt64($1.storageKeys.count) }
        return (UInt64(accessList.count), storageKeys)
    }

    /// Computes intrinsic gas and the EIP-7623 calldata floor directly from transaction data without
    /// changing the gasometer. The caller validates the transaction type and its permitted lists.
    ///
    /// - Parameters:
    ///   - data: The call's calldata or the creation's initcode.
    ///   - accessList: The transaction access list, ignored before Berlin.
    ///   - authorizationCount: The length of the authorization list, ignored for creation and before Prague.
    ///   - hardFork: The hard fork determining the prices.
    ///   - isContractCreation: Whether the transaction creates a contract.
    /// - Returns: The intrinsic gas and the calldata floor. The floor is zero before Prague.
    /// - Precondition: The input lengths and both costs fit `UInt64`, as required by `intrinsicGasAndGasFloor`.
    static func calculateIntrinsicGasAndGasFloor(
        data: [UInt8], accessList: [AccessListItem], authorizationCount: UInt64,
        hardFork: HardFork, isContractCreation: Bool
    ) -> (intrinsic: UInt64, floor: UInt64) {
        let cost = isContractCreation
            ? self.createTransactionCost(data: data, accessList: accessList)
            : self.callTransactionCost(data: data, accessList: accessList, authorizationCount: authorizationCount)
        return self.intrinsicGasAndGasFloor(cost: cost, hardFork: hardFork)
    }

    /// Prices a call or creation under the selected hard fork.
    /// A zero calldata byte costs 4 gas. Any other byte costs 68, or 16 from Istanbul (EIP-2028).
    /// From Berlin every access-list address and storage key is charged, including duplicates (EIP-2930).
    /// From Prague a call pays for every authorization, including entries that authorization processing
    /// later skips (EIP-7702). The floor depends on the transaction data alone.
    /// A list that the fork does not define is ignored; rejecting such a transaction is the caller's task.
    ///
    /// - Returns: The intrinsic gas and the calldata floor. The floor is zero before Prague.
    /// - Precondition: Both costs fit `UInt64`; an input that exceeds it traps on overflow. They fit while
    ///   the calldata bytes, access-list entries, key occurrences and authorizations that the fork charges
    ///   total fewer than 7 × 10^14. Bounding the input is the caller's task.
    static func intrinsicGasAndGasFloor(cost: TransactionCost, hardFork: HardFork) -> (intrinsic: UInt64, floor: UInt64) {
        // No element costs more than 25000 gas, which gives the bound in the precondition. Memory does
        // not enforce it: entries may share one key buffer, and every key occurrence is charged.
        // On overflow the ordinary arithmetic traps instead of wrapping into a smaller charge.
        let data: (zero: UInt64, nonZero: UInt64)
        let accessList: (addresses: UInt64, storageKeys: UInt64)
        var intrinsic: UInt64
        switch cost {
        case let .Call(zeros, nonZeros, addresses, keys, authorizationCount):
            data = (zeros, nonZeros)
            accessList = (addresses, keys)
            intrinsic = GasConstant.GAS_TRANSACTION_CALL
            if hardFork.isPrague() {
                intrinsic += GasConstant.GAS_PER_EMPTY_ACCOUNT_COST * authorizationCount
            }
        case let .Create(zeros, nonZeros, addresses, keys, initCodeCost):
            data = (zeros, nonZeros)
            accessList = (addresses, keys)
            // EIP-2 raised the creation base from 21000 to 53000. EIP-3860 adds the initcode word charge.
            intrinsic = hardFork.isHomestead() ? GasConstant.GAS_TRANSACTION_CREATE : GasConstant.GAS_TRANSACTION_CALL
            if hardFork.isShanghai() {
                intrinsic += initCodeCost
            }
        }

        // EIP-2028 reduced the price of a nonzero calldata byte from 68 to 16.
        let gasTransactionNonZeroData: UInt64 = hardFork.isIstanbul() ? 16 : 68
        intrinsic += GasConstant.GAS_TRANSACTION_ZERO_DATA * data.zero
        intrinsic += gasTransactionNonZeroData * data.nonZero
        if hardFork.isBerlin() {
            intrinsic += GasConstant.GAS_ACCESS_LIST_ADDRESS * accessList.addresses
            intrinsic += GasConstant.GAS_ACCESS_LIST_STORAGE_KEY * accessList.storageKeys
        }
        guard hardFork.isPrague() else {
            return (intrinsic, 0)
        }

        // EIP-7623 counts one calldata token per zero byte and four per nonzero byte.
        // Creation uses the same 21000 floor base as a call, excluding the creation and initcode charges.
        let tokensInCalldata = data.zero + 4 * data.nonZero
        return (intrinsic, GasConstant.GAS_TRANSACTION_CALL + GasConstant.TOTAL_COST_FLOOR_PER_TOKEN * tokensInCalldata)
    }

    /// Calculates the gas cost for a LOG instruction, excluding memory expansion.
    /// Formula: `375 + 8 * size + 375 * n`
    ///
    /// - Parameters:
    ///   - size: The nonnegative number of bytes in the log data.
    ///   - n: The number of topics, from 0 through 4.
    /// - Returns: The computed gas cost, or `nil` if it exceeds `UInt64` capacity.
    static func logCost(size: Int, n: Int) -> UInt64? {
        precondition(size >= 0 && (0 ... 4).contains(n), "LOG requires a nonnegative size and 0...4 topics.")
        let (dataCost, dataOverflow) = UInt64(size).multipliedReportingOverflow(by: GasConstant.LOGDATA)
        let (cost, costOverflow) = dataCost.addingReportingOverflow(GasConstant.LOG + GasConstant.LOGTOPIC * UInt64(n))

        return dataOverflow || costOverflow ? nil : cost
    }

    /// Calculates the total memory cost: `3 * N + floor(N * N / 512)`.
    ///
    /// This is the cumulative cost for `N` words, not the expansion cost.
    /// The caller subtracts the cost of the previously paid memory size.
    ///
    /// The square is evaluated at full width because it may exceed UInt64
    /// even when the quadratic term and the total cost still fit.
    /// For example, when `N == 2^32`, the square is `2^64`, but dividing
    /// it by 512 gives `2^55`.
    ///
    /// This function neither saturates the result nor checks the available
    /// gas budget. The caller must reject overflow and charge the expansion
    /// cost before allocating memory.
    ///
    /// - Parameter numWords: The nonnegative number of 32-byte words.
    /// - Returns: The exact cost and `false` if the total fits in UInt64;
    ///   otherwise, zero and `true`. Zero on overflow is not a valid gas cost.
    static func memoryGas(numWords: Int) -> (cost: UInt64, overflow: Bool) {
        let wordCount = UInt64(numWords)
        let quadraticDivisor: UInt64 = 512
        let quadraticShift = quadraticDivisor.trailingZeroBitCount

        // Preserve the entire square as two 64-bit words:
        // N^2 = high * 2^64 + low.
        let (high, low) = wordCount.multipliedFullWidth(by: wordCount)

        // N is not restricted to values whose square fits in UInt64,
        // so calculate the linear term with an explicit overflow check.
        let (linearCost, linearOverflow) = GasConstant.MEMORY.multipliedReportingOverflow(by: wordCount)

        // Since 512 == 2^9:
        // floor(N^2 / 512) = high * 2^55 + floor(low / 2^9).
        //
        // This quotient fits in UInt64 exactly when high < 512:
        // high >= 512 makes the first term at least 2^64.
        guard !linearOverflow && high < quadraticDivisor else {
            return (0, true)
        }

        // The validated high word contributes bits 55...63.
        // Shifting low right by 9 contributes bits 0...54 and discards
        // the remainder, implementing floor division.
        // These bit ranges do not overlap, so OR is equivalent to addition.
        let quadraticCost = (high << (UInt64.bitWidth - quadraticShift)) | (low >> quadraticShift)

        // Representable terms do not guarantee a representable sum.
        // For example, N == 97_184_015_232 passes the checks above,
        // but its total cost exceeds UInt64.max.
        let (totalGas, overflow) = linearCost.addingReportingOverflow(quadraticCost)
        return (overflow ? 0 : totalGas, overflow)
    }

    /// Calculates the gas cost for a "very low" and copy operation on a memory segment of a given size.
    ///
    /// The function first computes the copy cost by multiplying the number of memory words (derived from the given size)
    /// by `COPY`. It then adds the constant base cost `VERYLOW` to the computed copy cost.
    ///
    /// - Parameter size: The size of the memory segment to be copied.
    /// - Returns: The computed gas cost as a `UInt64`
    static func veryLowCopy(size: Int) -> UInt64 {
        // Overflow is impossible: the copy cost of any `Int` size is below 2^60.
        GasConstant.VERYLOW + self.costPerWord(size: size, multiple: GasConstant.COPY)
    }

    /// Calculates SLOAD pricing, including EIP-150, EIP-1884 and EIP-2929.
    ///
    /// - Parameters:
    ///   - hardFork: The hard fork determining storage access pricing.
    ///   - isCold: Whether the storage slot is cold; ignored before Berlin.
    /// - Returns: 50 before Tangerine, 200 until Istanbul, 800 until Berlin, then 2100 cold or 100 warm.
    static func sloadCost(hardFork: HardFork, isCold: Bool) -> UInt64 {
        if hardFork.isBerlin() {
            isCold ? GasConstant.COLD_SLOAD_COST : GasConstant.WARM_STORAGE_READ_COST
        } else if hardFork.isIstanbul() {
            800
        } else if hardFork.isTangerine() {
            200
        } else {
            50
        }
    }

    /// Calculates SSTORE cost; the EIP-2200 stipend check belongs to the opcode.
    ///
    /// - Parameters:
    ///   - hardFork: The hard fork determining storage pricing.
    ///   - original: The value at transaction start.
    ///   - current: The value before this write.
    ///   - new: The value to store.
    ///   - isCold: Whether the slot is cold; ignored before Berlin.
    /// - Returns: The write cost including the Berlin cold-slot surcharge.
    static func sstoreCost(hardFork: HardFork, original: H256, current: H256, new: H256, isCold: Bool) -> UInt64 {
        if !hardFork.isIstanbul() {
            return current.isZero && !new.isZero ? GasConstant.SSTORE_SET : GasConstant.SSTORE_RESET
        }

        let coldCost = hardFork.isBerlin() && isCold ? GasConstant.COLD_SLOAD_COST : 0
        if current == new || original != current {
            return coldCost + self.sloadCost(hardFork: hardFork, isCold: false)
        }
        let resetCost = hardFork.isBerlin() ? GasConstant.SSTORE_RESET - GasConstant.COLD_SLOAD_COST : GasConstant.SSTORE_RESET
        return coldCost + (original.isZero ? GasConstant.SSTORE_SET : resetCost)
    }

    /// Calculates the signed SSTORE refund delta, before the transaction refund cap.
    ///
    /// - Parameters:
    ///   - hardFork: The hard fork determining refund rules.
    ///   - original: The value at transaction start.
    ///   - current: The value before this write.
    ///   - new: The value to store.
    /// - Returns: The refund delta, including reversal of an earlier clearing refund.
    static func sstoreRefund(hardFork: HardFork, original: H256, current: H256, new: H256) -> Int64 {
        if !hardFork.isIstanbul() {
            return !current.isZero && new.isZero ? GasConstant.SSTORE_CLEARS : 0
        }
        if current == new {
            return 0
        }

        let clears: Int64 = hardFork.isLondon() ? 4800 : GasConstant.SSTORE_CLEARS
        var refund: Int64 = 0
        if !original.isZero {
            if current.isZero {
                refund -= clears
            } else if new.isZero {
                refund += clears
            }
        }
        if original == new {
            let resetCost = hardFork.isBerlin() ? GasConstant.SSTORE_RESET - GasConstant.COLD_SLOAD_COST : GasConstant.SSTORE_RESET
            let restoredCost = original.isZero ? GasConstant.SSTORE_SET : resetCost
            refund += Int64(restoredCost - self.sloadCost(hardFork: hardFork, isCold: false))
        }
        return refund
    }

    /// Calculates the account access cost shared by EXTCODESIZE and EXTCODECOPY.
    ///
    /// - Parameters:
    ///   - hardFork: The hard fork determining account access pricing.
    ///   - isCold: Whether the address is cold; ignored before Berlin.
    /// - Returns: 20 before Tangerine Whistle, 700 until Berlin, then the EIP-2929 cold or warm cost.
    static func extCodeAccessCost(hardFork: HardFork, isCold: Bool) -> UInt64 {
        if hardFork.isBerlin() {
            self.warmOrColdCost(isCold: isCold)
        } else if hardFork.isTangerine() {
            700
        } else {
            20
        }
    }

    /// Calculates EXTCODEHASH account access cost for an active opcode.
    ///
    /// - Parameters:
    ///   - hardFork: The hard fork determining account access pricing.
    ///   - isCold: Whether the address is cold; ignored before Berlin.
    /// - Returns: 400 before Istanbul, 700 until Berlin, then the EIP-2929 cold or warm cost.
    static func extCodeHashCost(hardFork: HardFork, isCold: Bool) -> UInt64 {
        if hardFork.isBerlin() {
            self.warmOrColdCost(isCold: isCold)
        } else if hardFork.isIstanbul() {
            700
        } else {
            400
        }
    }

    /// Calculates EXTCODECOPY account access and copy costs, excluding memory expansion.
    ///
    /// - Parameters:
    ///   - hardFork: The hard fork determining account access pricing.
    ///   - isCold: Whether the address is cold; ignored before Berlin.
    ///   - size: The nonnegative number of bytes to copy.
    /// - Returns: The account access cost plus three gas per 32-byte word, rounded up.
    static func extCodeCopyCost(hardFork: HardFork, isCold: Bool, size: Int) -> UInt64 {
        // Overflow is impossible: the copy cost of any `Int` size is below 2^60, and account access adds at most 2600.
        let copyCost = self.costPerWord(size: size, multiple: GasConstant.COPY)
        return self.extCodeAccessCost(hardFork: hardFork, isCold: isCold) + copyCost
    }

    /// Calculates the cost of all words by multiplying the number of memory words for a given size by the cost of one word.
    ///
    /// An `Int` size covers at most 2^58 words, so the product fits for any multiplier below 64. Opcodes charge 3 or 6
    /// gas per word. A larger product traps instead of wrapping into a smaller charge.
    ///
    /// - Parameters:
    ///   - size: The nonnegative memory size in bytes. A partial word is charged as a whole one.
    ///   - multiple: The gas charged for each word.
    /// - Returns: The total gas cost of all words.
    static func costPerWord(size: Int, multiple: UInt64) -> UInt64 {
        UInt64(Memory.numWords(size)) * multiple
    }

    /// Calculates the gas cost for the EXP opcode based on the hard fork and exponent value.
    ///
    /// The gas cost varies depending on the hard fork version and the size of the exponent:
    /// - For zero exponent: returns base EXP gas constant
    /// - For non-zero exponent: applies EIP-160 cost increase based on exponent byte size
    ///
    /// - Parameters:
    ///   - hardFork: The Ethereum hard fork version that determines gas pricing rules
    ///   - power: The exponent value (U256) used in the exponential operation
    /// - Returns: The calculated gas cost as UInt64
    ///
    /// - Note: EIP-160 (Spurious Dragon hard fork) increased the per-byte cost from 10 to 50 gas
    /// - Note: Overflow is impossible as the maximum value is `EXP + gasByte * 32`
    static func expCost(hardFork: HardFork, power: U256) -> UInt64 {
        if power.isZero {
            return GasConstant.EXP
        }
        // EIP-160: EXP cost increase
        let gasByte: UInt64 = hardFork.isSpuriousDragon() ? 50 : 10
        // `log2floor(power) / 8 + 1` is the byte length of the exponent.
        return GasConstant.EXP + gasByte * (Self.log2floor(power) / 8 + 1)
    }

    /// Calculates the floor of the base-2 logarithm of a 256-bit unsigned integer (For EXP opcode).
    ///
    /// - Parameter val: The 256-bit unsigned integer to calculate the log₂ floor for
    /// - Returns: The zero-based index of the most significant set bit, or 0 for zero, which `expCost` prices separately.
    static func log2floor(_ val: U256) -> UInt64 {
        val.isZero ? 0 : UInt64(255 - val.leadingZeroBitCount)
    }

    /// Calculates the gas cost for account access based on whether the account is cold or warm.
    ///
    /// This function implements EIP-2929 gas cost calculation for account access operations.
    /// Cold accounts require higher gas costs on first access, while warm accounts (already accessed
    /// in the current transaction) have reduced costs for subsequent operations.
    ///
    /// - Parameter isCold: A boolean indicating whether the account is cold (not previously accessed)
    /// - Returns: The gas cost as a UInt64 value - either COLD_ACCOUNT_ACCESS_COST for cold accounts
    ///           or WARM_STORAGE_READ_COST for warm accounts
    static func warmOrColdCost(isCold: Bool) -> UInt64 {
        if isCold {
            GasConstant.COLD_ACCOUNT_ACCESS_COST
        } else {
            GasConstant.WARM_STORAGE_READ_COST
        }
    }

    /// `KECCAK256` opcode cost calculation.
    static func keccak256Cost(size: Int) -> UInt64 {
        // Overflow is impossible: the word cost of any `Int` size is below 2^61.
        GasConstant.KECCAK256 + self.costPerWord(size: size, multiple: GasConstant.KECCAK256WORD)
    }
}
