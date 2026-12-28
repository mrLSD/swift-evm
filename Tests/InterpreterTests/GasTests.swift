@testable import Interpreter
import Nimble
import PrimitiveTypes
import Quick

final class InterpreterGasSpec: QuickSpec {
    override class func spec() {
        describe("Interpreter Gas") {
            context("Initializers") {
                it("initializes correctly with limit") {
                    let limit: UInt64 = 1000
                    let gas = Gas(limit: limit)

                    expect(gas.limit).to(equal(limit))
                    expect(gas.remaining).to(equal(limit))
                    expect(gas.refunded).to(equal(0))
                    expect(gas.floorGas).to(equal(0))
                    expect(gas.spent).to(equal(UInt64(0)))
                }

                it("initializes correctly without remaining gas") {
                    let limit: UInt64 = 1000
                    let gas = Gas(withoutRemain: limit)

                    expect(gas.limit).to(equal(limit))
                    expect(gas.remaining).to(equal(UInt64(0)))
                    expect(gas.refunded).to(equal(0))
                    expect(gas.floorGas).to(equal(0))
                    expect(gas.spent).to(equal(limit))
                }

                it("handles zero limit correctly") {
                    let limit: UInt64 = 0
                    let gas = Gas(limit: limit)

                    expect(gas.limit).to(equal(limit))
                    expect(gas.remaining).to(equal(limit))
                    expect(gas.refunded).to(equal(0))
                    expect(gas.spent).to(equal(UInt64(0)))
                }
            }

            context("recordCost(cost:)") {
                it("successfully records cost less than remaining gas") {
                    var gas = Gas(limit: 1000)
                    let cost: UInt64 = 300
                    let success = gas.recordCost(cost: cost)

                    expect(success).to(beTrue())
                    expect(gas.remaining).to(equal(700))
                    expect(gas.spent).to(equal(300))
                }

                it("successfully records cost equal to remaining gas") {
                    var gas = Gas(limit: 500)
                    let cost: UInt64 = 500
                    let success = gas.recordCost(cost: cost)

                    expect(success).to(beTrue())
                    expect(gas.remaining).to(equal(0))
                    expect(gas.spent).to(equal(500))
                }

                it("fails to record cost greater than remaining gas") {
                    var gas = Gas(limit: 400)
                    let cost: UInt64 = 500
                    let success = gas.recordCost(cost: cost)

                    expect(success).to(beFalse())
                    expect(gas.remaining).to(equal(400)) // Should remain unchanged
                    expect(gas.spent).to(equal(0))
                }

                it("handles cost of zero correctly") {
                    var gas = Gas(limit: 1000)
                    let cost: UInt64 = 0
                    let success = gas.recordCost(cost: cost)

                    expect(success).to(beTrue())
                    expect(gas.remaining).to(equal(1000))
                    expect(gas.spent).to(equal(0))
                }

                it("handles maximum UInt64 cost without overflow") {
                    var gas = Gas(limit: UInt64.max)
                    let cost: UInt64 = 1
                    let success = gas.recordCost(cost: cost)

                    expect(success).to(beTrue())
                    expect(gas.remaining).to(equal(UInt64.max - 1))
                    expect(gas.spent).to(equal(UInt64(1)))
                }

                it("fails to record cost when remaining is zero") {
                    var gas = Gas(withoutRemain: 1000)
                    let cost: UInt64 = 1
                    let success = gas.recordCost(cost: cost)

                    expect(success).to(beFalse())
                    expect(gas.remaining).to(equal(0))
                    expect(gas.spent).to(equal(1000))
                }
            }

            context("recordRefund(refund:)") {
                it("records a positive refund correctly") {
                    var gas = Gas(limit: 1000)
                    gas.recordRefund(refund: 200)

                    expect(gas.refunded).to(equal(200))
                }

                it("records a negative refund correctly") {
                    var gas = Gas(limit: 1000)
                    gas.recordRefund(refund: -150)

                    expect(gas.refunded).to(equal(-150))
                }

                it("cumulatively records multiple refunds") {
                    var gas = Gas(limit: 1000)
                    gas.recordRefund(refund: 100)
                    gas.recordRefund(refund: 200)
                    gas.recordRefund(refund: -50)

                    expect(gas.refunded).to(equal(250))
                }

                it("handles refund leading to zero refunded") {
                    var gas = Gas(limit: 1000)
                    gas.recordRefund(refund: 100)
                    gas.recordRefund(refund: -100)

                    expect(gas.refunded).to(equal(0))
                }

                it("handles maximum and minimum Int64 refunds without overflow") {
                    var gas = Gas(limit: 1000)
                    gas.recordRefund(refund: Int64.max)
                    gas.recordRefund(refund: Int64.min)

                    expect(gas.refunded).to(equal(-1))
                }

                it("traps when the counter would overflow Int64 (no silent wrap)") {
                    var gas = Gas(limit: 1000)
                    gas.recordRefund(refund: Int64.max)
                    expect {
                        gas.recordRefund(refund: 1)
                    }.to(throwAssertion())

                    gas = Gas(limit: 1000)
                    gas.recordRefund(refund: Int64.min)
                    expect {
                        gas.recordRefund(refund: -1)
                    }.to(throwAssertion())
                }
            }

            context("recordAuthorityRefund(refundedAccounts:)") {
                it("adds the EIP-7702 credit for each qualifying entry without changing the execution budget") {
                    let cases: [(count: UInt64, credit: Int64)] = [(0, 0), (1, 12500), (3, 37500)]
                    for initial: Int64 in [-50, 50] {
                        for item in cases {
                            var gas = Gas(limit: 100000)
                            _ = gas.recordCost(cost: 96000)
                            gas.recordRefund(refund: initial)
                            let detail = "initial refund \(initial), qualifying entries \(item.count)"

                            gas.recordAuthorityRefund(refundedAccounts: item.count)

                            expect(gas.refunded).to(equal(initial + item.credit), description: detail)
                            expect(gas.remaining).to(equal(4000), description: detail)
                            expect(gas.limit).to(equal(100000), description: detail)
                        }
                    }
                }

                it("credits the largest count that fits in Int64 and traps on the next one") {
                    // 737_869_762_948_382 * 12_500 is 807 below Int64.max. A wrapped larger credit would be negative.
                    let count: UInt64 = 737_869_762_948_382
                    var gas = Gas(limit: .max)
                    gas.recordAuthorityRefund(refundedAccounts: count)
                    expect(gas.refunded).to(equal(9_223_372_036_854_775_000))

                    expect(captureStandardError {
                        expect {
                            var gas = Gas(limit: .max)
                            gas.recordAuthorityRefund(refundedAccounts: count + 1)
                        }.to(throwAssertion())
                    }).to(contain("Not enough bits to represent the passed value"))

                    // This product is a multiple of 2^64 and would wrap to a zero refund.
                    expect {
                        var gas = Gas(limit: .max)
                        gas.recordAuthorityRefund(refundedAccounts: 1 << 62)
                    }.to(throwAssertion())
                }
            }

            context("setFinalRefund(isLondon:)") {
                it("sets final refund correctly when isLondon is true") {
                    var gas = Gas(limit: 1000)
                    gas.recordRefund(refund: 300)
                    let success = gas.recordCost(cost: 500) // spent = 500

                    expect(success).to(beTrue())
                    // maxRefundQuotient = 5
                    gas.setFinalRefund(isLondon: true)
                    // maxRefund = min(300, 500 / 5) = min(300, 100) = 100
                    expect(gas.refunded).to(equal(100))
                }

                it("sets final refund correctly when isLondon is false") {
                    var gas = Gas(limit: 1000)
                    gas.recordRefund(refund: 300)
                    let success = gas.recordCost(cost: 500) // spent = 500

                    expect(success).to(beTrue())
                    gas.setFinalRefund(isLondon: false) // maxRefundQuotient = 2
                    // maxRefund = min(300, 500 / 2) = min(300, 250) = 250
                    expect(gas.refunded).to(equal(250))
                }

                it("rounds the refund cap down at each hard fork") {
                    let preLondon = HardFork.allCases.prefix(while: { $0 != .London })
                    for fork in HardFork.allCases {
                        var gas = Gas(limit: 1000)
                        gas.recordRefund(refund: 300)
                        expect(gas.recordCost(cost: 499)).to(beTrue())

                        gas.setFinalRefund(isLondon: fork.isLondon())

                        expect(gas.refunded).to(equal(preLondon.contains(fork) ? 249 : 99), description: "fork \(fork)")
                    }
                }

                it("does not reduce refunded when it's less than maxRefund") {
                    var gas = Gas(limit: 1000)
                    gas.recordRefund(refund: 50)
                    let success = gas.recordCost(cost: 300) // spent = 300

                    expect(success).to(beTrue())
                    // maxRefundQuotient = 5
                    gas.setFinalRefund(isLondon: true)
                    // maxRefund = min(50, 300 / 5) = min(50, 60) = 50
                    expect(gas.refunded).to(equal(50))
                }

                it("sets refunded to maxRefund when refunded exceeds maxRefund") {
                    var gas = Gas(limit: 1000)
                    gas.recordRefund(refund: 200)
                    let success = gas.recordCost(cost: 300) // spent = 300

                    expect(success).to(beTrue())
                    // maxRefundQuotient = 2
                    gas.setFinalRefund(isLondon: false)
                    // maxRefund = min(200, 300 / 2) = min(200, 150) = 150
                    expect(gas.refunded).to(equal(150))
                }

                it("handles zero refund correctly") {
                    var gas = Gas(limit: 1000)
                    let success = gas.recordCost(cost: 500) // spent = 500

                    expect(success).to(beTrue())
                    gas.setFinalRefund(isLondon: true) // refunded = 0
                    expect(gas.refunded).to(equal(0))
                }

                it("handles negative refunded values correctly") {
                    var gas = Gas(limit: 1000)
                    gas.recordRefund(refund: -100)
                    let success = gas.recordCost(cost: 400) // spent = 400

                    expect(success).to(beTrue())
                    gas.setFinalRefund(isLondon: true) // maxRefundQuotient = 5
                    // maxRefund = min(UInt64(-100), 400 / 5) → min(??)
                    // Since refunded is Int64 and min is using UInt64(refunded), which is invalid if refunded is negative
                    // Need to ensure refunded is treated as UInt64 correctly
                    // Possibly, this should set refunded to 0 or handle accordingly
                    // Depending on implementation, but assuming min(UInt64(refunded), ...) where UInt64(refunded) would wrap around
                    // This might need clarification, but for testing, we'll check behavior
                    // If refunded is negative, UInt64(refunded) is a large number, so min would be spent / quotient
                    expect(gas.refunded).to(equal(0))
                }

                it("handles spent less than maxRefundQuotient correctly") {
                    var gas = Gas(limit: 1000)
                    gas.recordRefund(refund: 100)
                    let success = gas.recordCost(cost: 4) // spent = 4

                    expect(success).to(beTrue())
                    // maxRefundQuotient = 5
                    gas.setFinalRefund(isLondon: true)
                    // maxRefund = min(100, 4 / 5) = min(100, 0) = 0
                    expect(gas.refunded).to(equal(0))
                }
            }

            context("spent property") {
                it("calculates spent correctly after recording costs") {
                    var gas = Gas(limit: 1000)
                    let success1 = gas.recordCost(cost: 200)
                    expect(success1).to(beTrue())

                    let success2 = gas.recordCost(cost: 300)
                    expect(success2).to(beTrue())

                    expect(gas.spent).to(equal(500))
                }

                it("calculates spent correctly when remaining is zero") {
                    var gas = Gas(limit: 500)
                    let success = gas.recordCost(cost: 500)

                    expect(success).to(beTrue())
                    expect(gas.spent).to(equal(500))
                }

                it("calculates spent correctly with no costs recorded") {
                    let gas = Gas(limit: 800)

                    expect(gas.spent).to(equal(0))
                }
            }

            context("Edge Cases") {
                it("handles maximum UInt64 limit correctly") {
                    let limit = UInt64.max
                    let gas = Gas(limit: limit)

                    expect(gas.limit).to(equal(limit))
                    expect(gas.remaining).to(equal(limit))
                    expect(gas.spent).to(equal(UInt64(0)))
                }

                it("handles recordCost with maximum UInt64 correctly") {
                    var gas = Gas(limit: UInt64.max)
                    let cost = UInt64.max
                    let success = gas.recordCost(cost: cost)

                    expect(success).to(beTrue())
                    expect(gas.remaining).to(equal(UInt64(0)))
                    expect(gas.spent).to(equal(UInt64.max))
                }

                it("handles recordRefund leading to refunded exceeding Int64.max") {
                    var gas = Gas(limit: 1000)
                    gas.recordRefund(refund: Int64.max - 1)
                    gas.recordRefund(refund: 1)

                    expect(gas.refunded).to(equal(Int64.max))
                }

                it("handles recordRefund leading to refunded becoming negative beyond Int64.min") {
                    var gas = Gas(limit: 1000)
                    gas.recordRefund(refund: Int64.min + 1)
                    gas.recordRefund(refund: -1)

                    expect(gas.refunded).to(equal(Int64.min))
                }
            }

            context("transaction costs") {
                let address = H160(from: [UInt8](repeating: 0x11, count: 20))
                let other = H160(from: [UInt8](repeating: 0x22, count: 20))
                let key = H256(from: U256(from: 7))

                // Entries repeat an address and keys repeat a slot: all 4 addresses and 7 keys are charged.
                let list = [AccessListItem(address: address, storageKeys: [key, key]),
                            AccessListItem(address: address, storageKeys: [.ZERO, key]),
                            AccessListItem(address: other, storageKeys: []),
                            AccessListItem(address: other, storageKeys: [.ZERO, key, H256(from: U256(from: 8))])]

                it("collects the full call and creation inputs before fork pricing") {
                    let data = [UInt8](repeating: 0, count: 3) + [UInt8](repeating: 1, count: 30)
                    let call = GasCost.callTransactionCost(data: data, accessList: list, authorizationCount: 2)
                    let create = GasCost.createTransactionCost(data: data, accessList: list)

                    expect(call).to(equal(.Call(zeroDataLen: 3, nonZeroDataLen: 30, accessListAddressLen: 4,
                                                accessListStorageLen: 7, authorizationCount: 2)))
                    expect(create).to(equal(.Create(zeroDataLen: 3, nonZeroDataLen: 30, accessListAddressLen: 4,
                                                    accessListStorageLen: 7, initCodeCost: 4)))
                }

                it("rounds initcode up to 32-byte words independently of the size limit") {
                    let cases: [(length: Int, gas: UInt64)] = [
                        (0, 0), (1, 2), (31, 2), (32, 2), (33, 4), (63, 4), (64, 4), (65, 6),
                        (49151, 3072), (49152, 3072), (49153, 3074),
                    ]
                    for item in cases {
                        let data = [UInt8](repeating: 0, count: item.length)
                        expect(GasCost.initCodeCost(data: data)).to(equal(item.gas), description: "length \(item.length)")
                    }
                }

                it("prices every call component on each side of the Istanbul, Berlin and Prague boundaries") {
                    let forks = HardFork.allCases
                    let eras = [Array(forks.prefix(while: { $0 != .Istanbul })), [.Istanbul],
                                Array(forks.drop(while: { $0 != .Berlin }).prefix(while: { $0 != .Prague })),
                                Array(forks.drop(while: { $0 != .Prague }))]
                    expect(eras.flatMap { $0 }).to(equal(forks))
                    expect(eras[0].last).to(equal(.Constantinople))
                    expect(eras[2].last).to(equal(.Cancun))

                    let singleKeyEntry = AccessListItem(address: address, storageKeys: [key])
                    let long = [UInt8](repeating: 0xFF, count: 1000) + [UInt8](repeating: 0, count: 1000)
                    // Columns: calldata, access list, authorizations; then the intrinsic gas and the floor
                    // before Istanbul, on Istanbul, from Berlin and from Prague.
                    let cases: [([UInt8], [AccessListItem], UInt64, [(UInt64, UInt64)])] = [
                        ([], [], 0, [(21000, 0), (21000, 0), (21000, 0), (21000, 21000)]),
                        ([0], [], 0, [(21004, 0), (21004, 0), (21004, 0), (21004, 21010)]),
                        ([1], [], 0, [(21068, 0), (21016, 0), (21016, 0), (21016, 21040)]),
                        ([0x80], [], 0, [(21068, 0), (21016, 0), (21016, 0), (21016, 21040)]),
                        ([0xFF], [], 0, [(21068, 0), (21016, 0), (21016, 0), (21016, 21040)]),
                        (long, [], 0, [(93000, 0), (41000, 0), (41000, 0), (41000, 71000)]),
                        ([], [AccessListItem(address: address, storageKeys: [])], 0, [(21000, 0), (21000, 0), (23400, 0), (23400, 21000)]),
                        ([], [singleKeyEntry], 0, [(21000, 0), (21000, 0), (25300, 0), (25300, 21000)]),
                        ([], [singleKeyEntry, singleKeyEntry], 0, [(21000, 0), (21000, 0), (29600, 0), (29600, 21000)]),
                        ([], list, 0, [(21000, 0), (21000, 0), (43900, 0), (43900, 21000)]),
                        ([], [], 1, [(21000, 0), (21000, 0), (21000, 0), (46000, 21000)]),
                        ([], [], 3, [(21000, 0), (21000, 0), (21000, 0), (96000, 21000)]),
                        ([0, 1, 0, 0x80, 0], list, 2, [(21148, 0), (21044, 0), (43944, 0), (93944, 21110)])
                    ]

                    for (era, group) in eras.enumerated() {
                        for fork in group {
                            for (index, item) in cases.enumerated() {
                                let cost = GasCost.calculateIntrinsicGasAndGasFloor(
                                    data: item.0, accessList: item.1, authorizationCount: item.2, hardFork: fork, isContractCreation: false
                                )
                                let detail = "fork \(fork), case \(index)"
                                expect(cost.intrinsic).to(equal(item.3[era].0), description: detail)
                                expect(cost.floor).to(equal(item.3[era].1), description: detail)
                            }
                        }
                    }
                }

                it("prices creation across Homestead, Istanbul, Berlin, Shanghai and Prague") {
                    let forks = HardFork.allCases
                    let eras: [[HardFork]] = [
                        [.Frontier],
                        Array(forks.drop(while: { $0 != .Homestead }).prefix(while: { $0 != .Istanbul })),
                        [.Istanbul],
                        Array(forks.drop(while: { $0 != .Berlin }).prefix(while: { $0 != .Shanghai })),
                        Array(forks.drop(while: { $0 != .Shanghai }).prefix(while: { $0 != .Prague })),
                        Array(forks.drop(while: { $0 != .Prague })),
                    ]
                    expect(eras.flatMap { $0 }).to(equal(forks))
                    expect(eras[1].first).to(equal(.Homestead))
                    expect(eras[1].last).to(equal(.Constantinople))
                    expect(eras[3].first).to(equal(.Berlin))
                    expect(eras[3].last).to(equal(.Paris))
                    expect(eras[4].first).to(equal(.Shanghai))
                    expect(eras[4].last).to(equal(.Cancun))
                    expect(eras[5].first).to(equal(.Prague))

                    // Columns follow the six eras above. The floor uses only the 21000 base and data tokens.
                    let cases: [(data: [UInt8], list: [AccessListItem], prices: [(UInt64, UInt64)])] = [
                        ([], [], [(21000, 0), (53000, 0), (53000, 0), (53000, 0), (53000, 0), (53000, 21000)]),
                        ([0, 1, 0, 0x80, 0], list,
                         [(21148, 0), (53148, 0), (53044, 0), (75944, 0), (75946, 0), (75946, 21110)]),
                        (Array(repeating: 0, count: 32), [],
                         [(21128, 0), (53128, 0), (53128, 0), (53128, 0), (53130, 0), (53130, 21320)]),
                        (Array(repeating: 0xFF, count: 33), [],
                         [(23244, 0), (55244, 0), (53528, 0), (53528, 0), (53532, 0), (53532, 22320)]),
                        (Array(repeating: 1, count: 49152), [],
                         [(3_363_336, 0), (3_395_336, 0), (839_432, 0), (839_432, 0), (842_504, 0), (842_504, 1_987_080)]),
                    ]

                    for (era, group) in eras.enumerated() {
                        for fork in group {
                            for item in cases {
                                let detail = "fork \(fork), initcode length \(item.data.count)"
                                // The raw calculator ignores the authorization count for creation.
                                let cost = GasCost.calculateIntrinsicGasAndGasFloor(
                                    data: item.data, accessList: item.list, authorizationCount: 2, hardFork: fork, isContractCreation: true
                                )
                                expect(cost.intrinsic).to(equal(item.prices[era].0), description: detail)
                                expect(cost.floor).to(equal(item.prices[era].1), description: detail)
                            }
                        }
                    }
                }

                it("counts more than UInt32.max calldata tokens without allocating the payload") {
                    let forks = HardFork.allCases.drop(while: { $0 != .Prague })
                    expect(forks.first).to(equal(.Prague))
                    // 2^30 nonzero bytes produce 2^32 tokens and 2^25 initcode words.
                    let call = TransactionCost.Call(zeroDataLen: 0, nonZeroDataLen: 1 << 30, accessListAddressLen: 0,
                                                    accessListStorageLen: 0, authorizationCount: 0)
                    let create = TransactionCost.Create(zeroDataLen: 0, nonZeroDataLen: 1 << 30, accessListAddressLen: 0,
                                                        accessListStorageLen: 0, initCodeCost: 1 << 26)
                    for fork in forks {
                        let callGas = GasCost.intrinsicGasAndGasFloor(cost: call, hardFork: fork)
                        let createGas = GasCost.intrinsicGasAndGasFloor(cost: create, hardFork: fork)
                        expect(callGas.intrinsic).to(equal(17_179_890_184), description: "fork \(fork)")
                        expect(createGas.intrinsic).to(equal(17_247_031_048), description: "fork \(fork)")
                        expect(callGas.floor).to(equal(42_949_693_960), description: "fork \(fork)")
                        expect(createGas.floor).to(equal(42_949_693_960), description: "fork \(fork)")
                    }
                }

                it("ignores the authorization count and returns a zero floor before Prague") {
                    let forks = HardFork.allCases.prefix(while: { $0 != .Prague })
                    expect(forks.last).to(equal(.Cancun))
                    for fork in forks {
                        // The maximum count would trap if the function multiplied it before Prague.
                        let inputs = GasCost.callTransactionCost(data: [0], accessList: [], authorizationCount: .max)
                        let cost = GasCost.intrinsicGasAndGasFloor(cost: inputs, hardFork: fork)
                        expect(cost.intrinsic).to(equal(21004), description: "fork \(fork)")
                        expect(cost.floor).to(equal(0), description: "fork \(fork)")
                    }
                }

                it("returns the largest representable call intrinsic gas from Prague") {
                    let forks = HardFork.allCases.drop(while: { $0 != .Prague })
                    expect(forks.first).to(equal(.Prague))
                    let list = [AccessListItem(address: address, storageKeys: [key])]
                    let data = [UInt8](repeating: 1, count: 82)
                    // Every call price is a multiple of four, so the largest representable cost is UInt64.max - 3.
                    // 21000 + 82 × 16 + 2400 + 1900 + 25000 × 737_869_762_948_381 reaches it exactly.
                    let count: UInt64 = 737_869_762_948_381
                    for fork in forks {
                        let inputs = GasCost.callTransactionCost(data: data, accessList: list, authorizationCount: count)
                        let cost = GasCost.intrinsicGasAndGasFloor(cost: inputs, hardFork: fork)
                        expect(cost.intrinsic).to(equal(UInt64.max - 3), description: "fork \(fork)")
                        expect(cost.floor).to(equal(24280), description: "fork \(fork)")
                    }
                }
            }

            context("logCost") {
                it("charges per byte and topic without rounding data to words") {
                    for n in 0 ... 4 {
                        for size in [0, 1, 31, 32, 33, 1024] {
                            let expected = UInt64(375 + 375 * n + 8 * size)
                            expect(GasCost.logCost(size: size, n: n)).to(equal(expected), description: "size \(size), topics \(n)")
                        }
                    }
                }

                #if arch(arm64) || arch(x86_64)
                it("checks the last representable cost and the next byte") {
                    for n in 0 ... 4 {
                        let base = UInt64(375 + 375 * n)
                        let size = (UInt64.max - base) / 8
                        let expected = UInt64.max - (UInt64.max - base) % 8
                        expect(GasCost.logCost(size: Int(size), n: n)).to(equal(expected), description: "topics \(n)")
                        expect(GasCost.logCost(size: Int(size + 1), n: n)).to(beNil(), description: "topics \(n)")
                    }
                }

                it("rejects overflow of the data cost before adding the base cost") {
                    for size in [Int(UInt64.max / 8 + 1), Int.max] {
                        expect(GasCost.logCost(size: size, n: 0)).to(beNil(), description: "size \(size)")
                    }
                }
                #endif

                it("rejects arguments outside the precondition domain") {
                    for (size, n) in [(-1, 0), (0, -1), (0, 5)] {
                        expect(captureStandardError {
                            expect { _ = GasCost.logCost(size: size, n: n) }.to(throwAssertion())
                        }).to(contain("LOG requires a nonnegative size and 0...4 topics."), description: "size \(size), topics \(n)")
                    }
                }
            }

            context("costPerWord") {
                it("charges the given price for every started word") {
                    for (size, expected): (Int, UInt64) in [(0, 0), (32, 10), (33, 20), (70, 30)] {
                        let cost = GasCost.costPerWord(size: size, multiple: 10)
                        expect(cost).to(equal(expected), description: "size \(size)")
                    }
                }

                it("preserves word prices and totals above Int64.max") {
                    // A single word can cost UInt64.max. Two words can cross the signed boundary even if the price fits.
                    let cases: [(size: Int, price: UInt64, expected: UInt64)] = [
                        (32, .max, .max),
                        (33, 1 << 62, 1 << 63),
                        (33, UInt64.max / 2, UInt64.max - 1),
                    ]
                    for item in cases {
                        let cost = GasCost.costPerWord(size: item.size, multiple: item.price)
                        expect(cost).to(equal(item.expected), description: "size \(item.size), price \(item.price)")
                    }
                }

                it("traps on overflow instead of wrapping into a smaller charge") {
                    // Two words at 2^63 gas each cost 2^64, which would wrap to zero.
                    expect { _ = GasCost.costPerWord(size: 33, multiple: 1 << 63) }.to(throwAssertion())
                }
            }

            context("veryLowCopy") {
                it("adds three gas per started word to the base cost") {
                    for (size, expected): (Int, UInt64) in [(0, 3), (32, 6), (33, 9)] {
                        let cost = GasCost.veryLowCopy(size: size)
                        expect(cost).to(equal(expected), description: "size \(size)")
                    }
                }

                it("prices the maximum representable size exactly") {
                    let words = UInt64(Int.max) / 32 + 1
                    let cost = GasCost.veryLowCopy(size: Int.max)
                    expect(cost).to(equal(3 + 3 * words))
                }
            }

            context("keccak256Cost") {
                it("prices the maximum representable size exactly") {
                    let words = UInt64(Int.max) / 32 + 1
                    let cost = GasCost.keccak256Cost(size: Int.max)
                    expect(cost).to(equal(30 + 6 * words))
                }
            }

            context("SSTORE cost and refunds") {
                it("matches the storage transition table across all pricing eras") {
                    // Columns: original, current, new; cost/refund for legacy, Istanbul, Berlin and London.
                    let cases: [(UInt64, UInt64, UInt64, [(UInt64, Int64)])] = [
                        (0, 0, 0, [(5000, 0), (800, 0), (100, 0), (100, 0)]),
                        (0, 0, 1, [(20000, 0), (20000, 0), (20000, 0), (20000, 0)]),
                        (0, 1, 1, [(5000, 0), (800, 0), (100, 0), (100, 0)]),
                        (0, 1, 0, [(5000, 15000), (800, 19200), (100, 19900), (100, 19900)]),
                        (0, 1, 2, [(5000, 0), (800, 0), (100, 0), (100, 0)]),
                        (1, 1, 1, [(5000, 0), (800, 0), (100, 0), (100, 0)]),
                        (1, 1, 0, [(5000, 15000), (5000, 15000), (2900, 15000), (2900, 4800)]),
                        (1, 1, 2, [(5000, 0), (5000, 0), (2900, 0), (2900, 0)]),
                        (1, 0, 0, [(5000, 0), (800, 0), (100, 0), (100, 0)]),
                        (1, 0, 1, [(20000, 0), (800, -10800), (100, -12200), (100, -2000)]),
                        (1, 0, 2, [(20000, 0), (800, -15000), (100, -15000), (100, -4800)]),
                        (1, 2, 0, [(5000, 15000), (800, 15000), (100, 15000), (100, 4800)]),
                        (1, 2, 1, [(5000, 0), (800, 4200), (100, 2800), (100, 2800)]),
                        (1, 2, 2, [(5000, 0), (800, 0), (100, 0), (100, 0)]),
                        (1, 2, 3, [(5000, 0), (800, 0), (100, 0), (100, 0)])
                    ]
                    let forks = HardFork.allCases
                    let groups = [Array(forks.prefix(while: { $0 != .Istanbul })), [.Istanbul], [.Berlin],
                                  Array(forks.drop(while: { $0 != .London }))]
                    expect(groups.flatMap { $0 }).to(equal(forks))
                    for (era, group) in groups.enumerated() {
                        for fork in group {
                            for (original, current, new, expected) in cases {
                                for cold in [false, true] {
                                    let cost = GasCost.sstoreCost(hardFork: fork, original: H256(from: U256(from: original)),
                                                                 current: H256(from: U256(from: current)), new: H256(from: U256(from: new)), isCold: cold)
                                    let refund = GasCost.sstoreRefund(hardFork: fork, original: H256(from: U256(from: original)),
                                                                     current: H256(from: U256(from: current)), new: H256(from: U256(from: new)))
                                    let detail = "fork \(fork), original \(original), current \(current), new \(new), cold \(cold)"
                                    expect(cost).to(equal(expected[era].0 + (cold && era >= 2 ? 2100 : 0)), description: detail)
                                    expect(refund).to(equal(expected[era].1), description: detail)
                                }
                            }
                        }
                    }
                }
            }

            context("sloadCost") {
                it("prices every fork across the Tangerine, Istanbul and Berlin boundaries") {
                    let forks = HardFork.allCases
                    let groups: [([HardFork], UInt64, UInt64)] = [
                        (Array(forks.prefix(while: { $0 != .Tangerine })), 50, 50),
                        (Array(forks.drop(while: { $0 != .Tangerine }).prefix(while: { $0 != .Istanbul })), 200, 200),
                        (Array(forks.drop(while: { $0 != .Istanbul }).prefix(while: { $0 != .Berlin })), 800, 800),
                        (Array(forks.drop(while: { $0 != .Berlin })), 2100, 100)
                    ]
                    expect(groups.flatMap { $0.0 }).to(equal(forks))
                    for (group, cold, warm) in groups {
                        for fork in group {
                            expect(GasCost.sloadCost(hardFork: fork, isCold: true)).to(equal(cold), description: "fork \(fork)")
                            expect(GasCost.sloadCost(hardFork: fork, isCold: false)).to(equal(warm), description: "fork \(fork)")
                        }
                    }
                }
            }

            context("extCodeAccessCost") {
                it("prices account access for every hard fork, cold and warm") {
                    let prices: [HardFork: (cold: UInt64, warm: UInt64)] = [
                        .Frontier: (20, 20), .Homestead: (20, 20), .Tangerine: (700, 700), .SpuriousDragon: (700, 700),
                        .Byzantium: (700, 700), .Constantinople: (700, 700), .Istanbul: (700, 700), .Berlin: (2600, 100),
                        .London: (2600, 100), .Paris: (2600, 100), .Shanghai: (2600, 100), .Cancun: (2600, 100),
                        .Prague: (2600, 100), .Osaka: (2600, 100)
                    ]
                    expect(Set(prices.keys)).to(equal(Set(HardFork.allCases)))
                    for (fork, price) in prices {
                        let cold = GasCost.extCodeAccessCost(hardFork: fork, isCold: true)
                        let warm = GasCost.extCodeAccessCost(hardFork: fork, isCold: false)
                        expect(cold).to(equal(price.cold), description: "fork \(fork)")
                        expect(warm).to(equal(price.warm), description: "fork \(fork)")
                    }
                }
            }

            context("extCodeHashCost") {
                it("prices active forks independently of EXTCODESIZE and EXTCODECOPY") {
                    let prices: [(HardFork, UInt64, UInt64)] = [
                        (.Constantinople, 400, 400), (.Istanbul, 700, 700),
                        (.Berlin, 2600, 100), (.London, 2600, 100), (.Paris, 2600, 100),
                        (.Shanghai, 2600, 100), (.Cancun, 2600, 100), (.Prague, 2600, 100), (.Osaka, 2600, 100)
                    ]

                    for (fork, cold, warm) in prices {
                        expect(GasCost.extCodeHashCost(hardFork: fork, isCold: true)).to(equal(cold))
                        expect(GasCost.extCodeHashCost(hardFork: fork, isCold: false)).to(equal(warm))
                    }
                }
            }

            context("extCodeCopyCost") {
                it("prices access by hard fork and rounds copied words without a VERYLOW surcharge") {
                    let cases: [(HardFork, Bool, UInt64)] = [
                        (.Frontier, true, 20), (.Homestead, false, 20),
                        (.Tangerine, true, 700), (.Istanbul, false, 700),
                        (.Berlin, true, 2600), (.Berlin, false, 100),
                        (.Prague, true, 2600), (.Osaka, false, 100)
                    ]
                    for (fork, cold, base) in cases {
                        for (size, copyCost) in [(0, 0), (1, 3), (31, 3), (32, 3), (33, 6), (64, 6), (65, 9)] {
                            let cost = GasCost.extCodeCopyCost(hardFork: fork, isCold: cold, size: size)
                            expect(cost).to(equal(base + UInt64(copyCost)), description: "fork \(fork), cold \(cold), size \(size)")
                        }
                    }
                }

                it("accepts the maximum representable size without arithmetic overflow") {
                    let words = UInt64(Int.max) / 32 + 1
                    let cost = GasCost.extCodeCopyCost(hardFork: .Berlin, isCold: true, size: Int.max)
                    expect(cost).to(equal(2600 + 3 * words))
                }

                it("rejects negative sizes with the memory size contract") {
                    for size in [-1, Int.min] {
                        expect(captureStandardError {
                            expect { _ = GasCost.extCodeCopyCost(hardFork: .Berlin, isCold: true, size: size) }.to(throwAssertion())
                        }).to(contain("Memory size must be nonnegative."))
                    }
                }
            }

            context("memoryGas") {
                it("success") {
                    let numWords = 30
                    // Gas.Memory numWords + numWords * numWords
                    let expected = 3 * numWords + numWords * numWords / 512

                    let (res, overflow) = GasCost.memoryGas(numWords: numWords)
                    expect(overflow).to(beFalse())
                    expect(res).to(equal(UInt64(expected)))
                }

                it("calculates correctly for small values") {
                    let numWords = 10
                    let expected: UInt64 = 30

                    let (res, overflow) = GasCost.memoryGas(numWords: numWords)

                    expect(overflow).to(beFalse())
                    expect(res).to(equal(expected))
                }

                it("preserves the full square until division and detects only final overflow") {
                    // Expected values use Python integers: 3*n + n*n//512.
                    let cases: [(words: UInt64, cost: UInt64, overflow: Bool)] = [
                        (0, 0, false),
                        (1, 3, false),
                        (22, 66, false),
                        (23, 70, false),
                        (511, 2043, false),
                        (512, 2048, false),
                        (513, 2053, false),
                        (91917, 16777186, false),
                        (91918, 16777548, false),
                        (4294967295, 36028809887088637, false),
                        (4294967296, 36028809903865856, false),
                        (4294967297, 36028809920643075, false),
                        (97184015230, 18446744073241248723, false),
                        (97184015231, 18446744073620873785, false),
                        (97184015232, 0, true),
                        (97184015999, 0, true),
                        (97184016000, 0, true),
                        (9223372036854775807, 0, true)
                    ]
                    for testCase in cases {
                        guard let words = Int(exactly: testCase.words) else { continue }
                        let actual = GasCost.memoryGas(numWords: words)
                        expect(actual.cost).to(equal(testCase.cost), description: "words=\(testCase.words)")
                        expect(actual.overflow).to(equal(testCase.overflow), description: "words=\(testCase.words)")
                    }
                }

                it("rejects unaffordable expansion before allocation at the old square overflow boundary") {
                    let m = TestMachine.machine(opcode: .MLOAD, gasLimit: 1 << 24)
                    // A 32-byte read ending at 2^37 bytes requires 2^32 memory words.
                    m.stackPush(value: U256(from: (UInt64(1) << 37) - 32))
                    m.evalLoop()
                    expect(m.machineStatus).to(equal(.Exit(.Error(.OutOfGas))))
                    expect(m.memory.effectiveLength).to(equal(0))
                    // On 32-bit hosts the offset fails conversion before the base charge.
                    #if _pointerBitWidth(_32)
                    let charged: UInt64 = 0
                    #else
                    let charged: UInt64 = 3
                    #endif
                    expect(m.gas.remaining).to(equal((UInt64(1) << 24) - charged))
                }

                it("prices Int.max bytes on 32-bit hosts and reports overflow on 64-bit hosts") {
                    let (cost, overflow) = GasCost.memoryGas(numWords: Memory.numWords(Int.max))
                    #if _pointerBitWidth(_32)
                    // Int32.max bytes round up to 2^26 words.
                    expect(overflow).to(beFalse())
                    expect(cost).to(equal(8_796_294_348_800))
                    #else
                    expect(overflow).to(beTrue())
                    expect(cost).to(equal(0))
                    #endif
                }
            }

            context("memory resize gas cost") {
                it("overflow for end") {
                    var gas = Gas(limit: 1024)
                    let res = gas.memoryGas.resize(end: Int.max, length: 1)
                    expect(res).to(beFailure { error in
                        expect(error).to(matchError(Machine.ExitError.OutOfGas))
                    })
                }

                it("overflow for length") {
                    var gas = Gas(limit: 1024)
                    let res = gas.memoryGas.resize(end: 1, length: Int.max)
                    expect(res).to(beFailure { error in
                        expect(error).to(matchError(Machine.ExitError.OutOfGas))
                    })
                }

                it("checks the cost of a range ending just below Int.max") {
                    var gas = Gas(limit: 1024)
                    let res = gas.memoryGas.resize(end: Int.max / 2 - 1, length: Int.max / 2 - 1)
                    #if _pointerBitWidth(_32)
                    expect(res).to(beSuccess(.Resized(8_796_294_348_800)))
                    expect(gas.memoryGas).to(equal(MemoryGas(numWords: 67_108_864, gasCost: 8_796_294_348_800)))
                    #else
                    expect(res).to(beFailure(equal(.OutOfGas)))
                    expect(gas.memoryGas).to(equal(MemoryGas()))
                    #endif
                }

                it("success") {
                    var gas = Gas(limit: 1024)
                    let res = gas.memoryGas.resize(end: 31, length: 66)
                    expect(res).to(beSuccess(.Resized(12)))
                }

                it("numWords unchanged") {
                    var gas = Gas(limit: 1024)
                    let res1 = gas.memoryGas.resize(end: 31, length: 66)
                    expect(res1).to(beSuccess(.Resized(12)))

                    let res2 = gas.memoryGas.resize(end: 10, length: 20)
                    expect(res2).to(beSuccess(.Unchanged))
                    expect(gas.memoryGas.gasCost).to(equal(12))
                }

                it("numWords changed twice") {
                    var gas = Gas(limit: 1024)
                    let res1 = gas.memoryGas.resize(end: 12, length: 21)
                    expect(res1).to(beSuccess(.Resized(6)))
                    expect(gas.memoryGas.gasCost).to(equal(6))

                    let res2 = gas.memoryGas.resize(end: 31, length: 66)
                    expect(res2).to(beSuccess(.Resized(6)))
                    expect(gas.memoryGas.gasCost).to(equal(12))
                }
            }

            context("expCost") {
                it("pow 0") {
                    let result = GasCost.expCost(hardFork: HardFork.SpuriousDragon, power: U256.ZERO)
                    let expected: UInt64 = GasConstant.EXP

                    expect(result).to(equal(expected))
                }

                it("pow 6") {
                    let result = GasCost.expCost(hardFork: HardFork.SpuriousDragon, power: U256(from: 6))
                    let expected: UInt64 = 60

                    expect(result).to(equal(expected))
                }

                it("pow 6 - Tangerine hard fork") {
                    let result = GasCost.expCost(hardFork: HardFork.Tangerine, power: U256(from: 6))
                    let expected: UInt64 = 20

                    expect(result).to(equal(expected))
                }
            }

            context("log2floor") {
                it("log2floor [0,0,0,0]") {
                    let u256Value = U256(from: [0, 0, 0, 0])
                    let result = GasCost.log2floor(u256Value)
                    let expected: UInt64 = 0

                    expect(result).to(equal(expected))
                }

                it("log2floor [2,0,0,0]") {
                    let u256Value = U256(from: [2, 0, 0, 0])
                    let result = GasCost.log2floor(u256Value)
                    let expected: UInt64 = 1

                    expect(result).to(equal(expected))
                }

                it("log2floor [1,0,0,0]") {
                    let u256Value = U256(from: [1, 0, 0, 0])
                    let result = GasCost.log2floor(u256Value)
                    let expected: UInt64 = 0

                    expect(result).to(equal(expected))
                }

                it("log2floor [0,1,0,0]") {
                    let u256Value = U256(from: [0, 1, 0, 0])
                    let result = GasCost.log2floor(u256Value)
                    let expected: UInt64 = 64

                    expect(result).to(equal(expected))
                }

                it("log2floor [0,0,1,0]") {
                    let u256Value = U256(from: [0, 0, 1, 0])
                    let result = GasCost.log2floor(u256Value)
                    let expected: UInt64 = 128

                    expect(result).to(equal(expected))
                }

                it("log2floor [0,0,0,1]") {
                    let u256Value = U256(from: [0, 0, 0, 1])
                    let result = GasCost.log2floor(u256Value)
                    let expected: UInt64 = 192

                    expect(result).to(equal(expected))
                }
            }

            context("warm and cold address") {
                it("warm address") {
                    let result = GasCost.warmOrColdCost(isCold: false)
                    let expected: UInt64 = GasConstant.WARM_STORAGE_READ_COST

                    expect(result).to(equal(expected))
                }

                it("cold address") {
                    let result = GasCost.warmOrColdCost(isCold: true)
                    let expected: UInt64 = GasConstant.COLD_ACCOUNT_ACCESS_COST

                    expect(result).to(equal(expected))
                }
            }

            context("recordTransaction") {
                let addr1 = TestHandler.address1
                let addr2 = TestHandler.address2
                let key1 = H256.MAX

                func chargedGas(limit: UInt64, spent: UInt64) -> Gas {
                    var gas = Gas(limit: limit)
                    _ = gas.recordCost(cost: spent)
                    gas.recordRefund(refund: 5)
                    return gas
                }

                func expectCharge(_ gas: Gas, from before: Gas, remaining: UInt64, floor: UInt64) {
                    expect(gas.remaining).to(equal(remaining))
                    expect(gas.floorGas).to(equal(floor))
                    expect(gas.limit).to(equal(before.limit))
                    expect(gas.refunded).to(equal(before.refunded))
                    expect(gas.memoryGas).to(equal(before.memoryGas))
                }

                it("charges the fork's exact cost and rejects a budget one gas short without charging") {
                    let beforeIstanbul = HardFork.allCases.prefix(while: { $0 != .Istanbul })
                    let fromIstanbul = HardFork.allCases.drop(while: { $0 != .Istanbul })
                    let untilBerlin = fromIstanbul.prefix(while: { $0 != .Berlin })
                    let fromBerlin = fromIstanbul.drop(while: { $0 != .Berlin })
                    let untilPrague = fromBerlin.prefix(while: { $0 != .Prague })
                    let fromPrague = fromBerlin.drop(while: { $0 != .Prague })

                    expect(beforeIstanbul.last).to(equal(.Constantinople))
                    expect(untilBerlin.first).to(equal(.Istanbul))
                    expect(untilBerlin.last).to(equal(.Istanbul))
                    expect(untilPrague.first).to(equal(.Berlin))
                    expect(untilPrague.last).to(equal(.Cancun))
                    expect(fromPrague.first).to(equal(.Prague))

                    let data: [UInt8] = [0, 1, 0, 0x80, 0]
                    // Entries repeat an address and keys repeat a slot: all 4 addresses and 7 keys are charged.
                    let list = [
                        AccessListItem(address: addr1, storageKeys: [key1, key1]),
                        AccessListItem(address: addr1, storageKeys: [.ZERO, key1]),
                        AccessListItem(address: addr2, storageKeys: []),
                        AccessListItem(address: addr2, storageKeys: [.ZERO, key1, H256(from: U256(from: 8))]),
                    ]
                    let groups: [(ArraySlice<HardFork>, UInt64, UInt64)] = [
                        (beforeIstanbul, 21148, 0), (untilBerlin, 21044, 0),
                        (untilPrague, 43944, 0), (fromPrague, 93944, 21110),
                    ]

                    let cost = GasCost.callTransactionCost(data: data, accessList: list, authorizationCount: 2)
                    for (forks, intrinsic, floor) in groups {
                        for fork in forks {
                            var meter = Gas(limit: intrinsic)
                            let original = meter
                            let charge = meter.recordTransaction(cost: cost, hardFork: fork)

                            expect(charge).to(beSuccess(), description: "fork \(fork)")
                            expectCharge(meter, from: original, remaining: 0, floor: floor)

                            // Both limits cover the floor. The budget is one gas short either at entry or after a prior charge.
                            var partiallySpent = Gas(limit: intrinsic + 10)
                            _ = partiallySpent.recordCost(cost: 11)
                            partiallySpent.recordRefund(refund: 5)
                            for gas in [Gas(limit: intrinsic - 1), partiallySpent] {
                                let detail = "fork \(fork), limit \(gas.limit), spent \(gas.spent)"
                                var short = gas
                                let before = short
                                let rejected = short.recordTransaction(cost: cost, hardFork: fork)

                                expect(rejected).to(beFailure(equal(.OutOfGas)), description: detail)
                                expect(short).to(equal(before), description: detail)
                            }
                        }
                    }
                }

                it("charges the base for an empty call and records the same amount as the floor from Prague") {
                    let beforePrague = HardFork.allCases.prefix(while: { $0 != .Prague })
                    let fromPrague = HardFork.allCases.drop(while: { $0 != .Prague })
                    expect(beforePrague.last).to(equal(.Cancun))
                    expect(fromPrague.first).to(equal(.Prague))

                    let cost = GasCost.callTransactionCost(data: [], accessList: [], authorizationCount: 0)
                    for fork in beforePrague {
                        var root = Gas(limit: 21000)
                        let charge = root.recordTransaction(cost: cost, hardFork: fork)

                        expect(charge).to(beSuccess(), description: "fork \(fork)")
                        expect(root.floorGas).to(equal(0), description: "fork \(fork)")
                        expect(root.remaining).to(equal(0), description: "fork \(fork)")
                    }

                    let cases: [(limit: UInt64, remaining: UInt64)] = [(21000, 0), (21001, 1)]
                    for fork in fromPrague {
                        var short = Gas(limit: 20999)
                        let before = short
                        let rejected = short.recordTransaction(cost: cost, hardFork: fork)
                        expect(rejected).to(beFailure(equal(.OutOfGas)), description: "fork \(fork)")
                        expect(short).to(equal(before), description: "fork \(fork)")

                        for item in cases {
                            let detail = "fork \(fork), limit \(item.limit)"
                            var root = Gas(limit: item.limit)
                            let charge = root.recordTransaction(cost: cost, hardFork: fork)

                            expect(charge).to(beSuccess(), description: detail)
                            expect(root.floorGas).to(equal(21000), description: detail)
                            expect(root.remaining).to(equal(item.remaining), description: detail)
                        }
                    }
                }

                it("charges every authorization before any refund") {
                    let forks = HardFork.allCases.drop(while: { $0 != .Prague })
                    expect(forks.first).to(equal(.Prague))

                    for fork in forks {
                        var root = Gas(limit: 100_000)
                        let cost = GasCost.callTransactionCost(data: [], accessList: [], authorizationCount: 2)
                        let charge = root.recordTransaction(cost: cost, hardFork: fork)

                        // The base 21000 and two authorizations at 25000 leave 29000 for execution.
                        expect(charge).to(beSuccess(), description: "fork \(fork)")
                        expect(root.floorGas).to(equal(21000), description: "fork \(fork)")
                        expect(root.refunded).to(equal(0), description: "fork \(fork)")
                        expect(root.remaining).to(equal(29000), description: "fork \(fork)")

                        let budget = root.calcGasLimitAndRecord(targetGas: 100_000)
                        expect(budget).to(equal(29_000), description: "fork \(fork)")
                        expect(root.remaining).to(equal(0), description: "fork \(fork)")
                        expect(root.floorGas).to(equal(21_000), description: "fork \(fork)")
                        expect(root.refunded).to(equal(0), description: "fork \(fork)")
                    }
                }

                it("changes only the remaining gas and floor on success") {
                    let forks = HardFork.allCases.drop(while: { $0 != .Prague })
                    expect(forks.first).to(equal(.Prague))
                    let list = [AccessListItem(address: addr2, storageKeys: [.ZERO])]

                    for fork in forks {
                        var meter = chargedGas(limit: 100_000, spent: 7)
                        let before = meter
                        let cost = GasCost.callTransactionCost(data: [0, 1], accessList: list, authorizationCount: 1)
                        let charge = meter.recordTransaction(cost: cost, hardFork: fork)

                        // 21000 + 4 + 16 + 2400 + 1900 + 25000. The existing refund is preserved.
                        expect(charge).to(beSuccess(), description: "fork \(fork)")
                        expectCharge(meter, from: before, remaining: 49673, floor: 21050)
                    }
                }

                it("checks the calldata floor against the limit and reserves only the regular intrinsic gas") {
                    let forks = HardFork.allCases.drop(while: { $0 != .Prague })
                    expect(forks.first).to(equal(.Prague))

                    // 0xFF and 0x00 cost 20 regular gas and 50 floor gas. A prior charge distinguishes
                    // the transaction limit from the available gas when checking the floor.
                    for fork in forks {
                        var root = chargedGas(limit: 21050, spent: 10)
                        let cost = GasCost.callTransactionCost(data: [0xFF, 0], accessList: [], authorizationCount: 0)
                        let charge = root.recordTransaction(cost: cost, hardFork: fork)

                        expect(charge).to(beSuccess(), description: "fork \(fork)")
                        expect(root.floorGas).to(equal(21050), description: "fork \(fork)")
                        expect(root.remaining).to(equal(20), description: "fork \(fork)")
                        expect(root.refunded).to(equal(5), description: "fork \(fork)")
                    }
                }

                it("applies the calldata floor to the limit only from Prague") {
                    let beforePrague = HardFork.allCases.prefix(while: { $0 != .Prague })
                    let fromPrague = HardFork.allCases.drop(while: { $0 != .Prague })
                    expect(beforePrague.last).to(equal(.Cancun))
                    expect(fromPrague.first).to(equal(.Prague))

                    // One zero byte costs 21004. From Prague its floor of 21010 exceeds this limit.
                    for fork in beforePrague {
                        var root = Gas(limit: 21004)
                        let cost = GasCost.callTransactionCost(data: [0], accessList: [], authorizationCount: 0)
                        let charge = root.recordTransaction(cost: cost, hardFork: fork)

                        expect(charge).to(beSuccess(), description: "fork \(fork)")
                        expect(root.floorGas).to(equal(0), description: "fork \(fork)")
                        expect(root.remaining).to(equal(0), description: "fork \(fork)")
                    }

                    for fork in fromPrague {
                        var root = Gas(limit: 21004)
                        let cost = GasCost.callTransactionCost(data: [0], accessList: [], authorizationCount: 0)
                        let charge = root.recordTransaction(cost: cost, hardFork: fork)

                        expect(charge).to(beFailure(equal(.OutOfGas)), description: "fork \(fork)")
                        expect(root.remaining).to(equal(21004), description: "fork \(fork)")
                    }
                }

                it("enforces the calldata floor even when the intrinsic charge includes list entries") {
                    let forks = HardFork.allCases.drop(while: { $0 != .Prague })
                    expect(forks.first).to(equal(.Prague))

                    let list = [AccessListItem(address: addr1, storageKeys: [])]
                    // The floor exceeds the regular price by 6 per zero byte and 24 per nonzero byte.
                    // 401 zeros cover the 2400 address charge, and 1042 nonzeros cover one 25000 authorization.
                    let cases: [(data: [UInt8], list: [AccessListItem], authorizations: UInt64, floor: UInt64, remaining: UInt64)] = [
                        ([0], [], 0, 21010, 6),
                        (Array(repeating: 0, count: 401), list, 0, 25010, 6),
                        (Array(repeating: 0xFF, count: 1042), [], 1, 62680, 8),
                    ]

                    for fork in forks {
                        for item in cases {
                            let detail = "fork \(fork), calldata length \(item.data.count)"
                            var short = Gas(limit: item.floor - 1)
                            let before = short
                            let cost = GasCost.callTransactionCost(data: item.data, accessList: item.list, authorizationCount: item.authorizations)
                            let rejected = short.recordTransaction(cost: cost, hardFork: fork)

                            expect(rejected).to(beFailure(equal(.OutOfGas)), description: detail)
                            expect(short).to(equal(before), description: detail)

                            var root = Gas(limit: item.floor)
                            let charge = root.recordTransaction(cost: cost, hardFork: fork)

                            expect(charge).to(beSuccess(), description: detail)
                            expect(root.floorGas).to(equal(item.floor), description: detail)
                            expect(root.remaining).to(equal(item.remaining), description: detail)
                        }
                    }
                }

                it("preserves the gasometer when the limit or remaining gas is insufficient") {
                    let forks = HardFork.allCases.drop(while: { $0 != .Prague })
                    expect(forks.first).to(equal(.Prague))
                    // 0xFF and 0x00 cost 21020 regular gas with a floor of 21050. In the first two cases only
                    // the floor fails, without and with an earlier charge. In the third the limit covers both
                    // costs, but the remaining budget is one below the intrinsic charge. The last two limits
                    // cover neither cost.
                    let cases: [(limit: UInt64, spent: UInt64)] = [(21049, 0), (21049, 1), (21050, 31), (21019, 0), (0, 0)]

                    for fork in forks {
                        for item in cases {
                            let detail = "fork \(fork), limit \(item.limit), spent \(item.spent)"
                            var root = chargedGas(limit: item.limit, spent: item.spent)
                            let before = root
                            let cost = GasCost.callTransactionCost(data: [0xFF, 0], accessList: [], authorizationCount: 0)
                            let charge = root.recordTransaction(cost: cost, hardFork: fork)

                            expect(charge).to(beFailure(equal(.OutOfGas)), description: detail)
                            expect(root).to(equal(before), description: detail)
                        }
                    }
                }

                it("charges an intrinsic cost near the top of the UInt64 range") {
                    let forks = HardFork.allCases.drop(while: { $0 != .Prague })
                    expect(forks.first).to(equal(.Prague))
                    // 21000 + 25000 × 737_869_762_948_381 leaves 5615 of UInt64.max.
                    for fork in forks {
                        var root = Gas(limit: .max)
                        let cost = GasCost.callTransactionCost(data: [], accessList: [], authorizationCount: 737_869_762_948_381)
                        let charge = root.recordTransaction(cost: cost, hardFork: fork)

                        expect(charge).to(beSuccess(), description: "fork \(fork)")
                        expect(root.floorGas).to(equal(21000), description: "fork \(fork)")
                        expect(root.remaining).to(equal(5615), description: "fork \(fork)")
                    }
                }
            }

            context("calcGasLimitAndRecord(targetGas:)") {
                it("reserves at most the remaining gas, including zero and UInt64.max") {
                    let cases: [(available: UInt64, target: UInt64, reserved: UInt64, left: UInt64)] = [
                        (0, 0, 0, 0), (0, 1, 0, 0), (100, 0, 0, 100),
                        (100, 40, 40, 60), (100, 100, 100, 0), (100, 101, 100, 0),
                        (79_000, 100_000, 79_000, 0), (.max, .max, .max, 0),
                    ]
                    for item in cases {
                        var gas = Gas(limit: item.available)
                        let reserved = gas.calcGasLimitAndRecord(targetGas: item.target)
                        let detail = "available \(item.available), target \(item.target)"

                        expect(reserved).to(equal(item.reserved), description: detail)
                        expect(gas.remaining).to(equal(item.left), description: detail)
                    }
                }

                it("reserves each call from the remainder without a nested call's 63/64 cap") {
                    var gas = Gas(limit: 104)
                    let first = gas.calcGasLimitAndRecord(targetGas: 40)

                    expect(first).to(equal(40))
                    expect(gas.remaining).to(equal(64))

                    let second = gas.calcGasLimitAndRecord(targetGas: 65)

                    expect(second).to(equal(64))
                    expect(gas.remaining).to(equal(0))
                }

                it("preserves the limit, signed refund, memory and transaction floor on every fork") {
                    let cost = GasCost.callTransactionCost(data: [], accessList: [], authorizationCount: 0)
                    for fork in HardFork.allCases {
                        for refund: Int64 in [-50, 50] {
                            var gas = Gas(limit: 22_000)
                            expect(gas.recordTransaction(cost: cost, hardFork: fork)).to(beSuccess())
                            gas.recordRefund(refund: refund)
                            _ = gas.memoryGas.resize(end: 0, length: 64)
                            let before = gas
                            let reserved = gas.calcGasLimitAndRecord(targetGas: 100)
                            let detail = "fork \(fork), refund \(refund)"

                            expect(reserved).to(equal(100), description: detail)
                            expect(gas.remaining).to(equal(900), description: detail)
                            expect(gas.limit).to(equal(22_000), description: detail)
                            expect(gas.refunded).to(equal(refund), description: detail)
                            expect(gas.memoryGas).to(equal(before.memoryGas), description: detail)
                            expect(gas.floorGas).to(equal(before.floorGas), description: detail)
                        }
                    }
                }
            }

            context("returnGas(remaining:)") {
                it("returns the unused part of a UInt64.max budget across the first quadratic MLOAD charge") {
                    // A 32-byte read at 672 fits in 22 words. Moving it one byte further
                    // requires word 23, the first to incur quadratic gas. PUSH2 and MLOAD cost 6.
                    let cases: [(code: [UInt8], words: Int, expansion: UInt64, spent: UInt64)] = [
                        ([Opcode.STOP.rawValue], 0, 0, 0),
                        ([Opcode.PUSH2.rawValue, 0x02, 0xA0, Opcode.MLOAD.rawValue], 22, 66, 72),
                        ([Opcode.PUSH2.rawValue, 0x02, 0xA1, Opcode.MLOAD.rawValue], 23, 70, 76),
                    ]
                    for fork in HardFork.allCases {
                        for item in cases {
                            let detail = "fork \(fork), words \(item.words)"
                            var gas = Gas(limit: .max)
                            let reserved = gas.calcGasLimitAndRecord(targetGas: .max)
                            expect(reserved).to(equal(UInt64.max), description: detail)
                            expect(gas.remaining).to(equal(0), description: detail)

                            let machine = TestMachine.machine(rawCode: item.code, gasLimit: reserved, hardFork: fork)
                            machine.evalLoop()

                            expect(machine.machineStatus).to(equal(.Exit(.Success(.Stop))), description: detail)
                            let stack: [U256] = item.words == 0 ? [] : [.ZERO]
                            expect(machine.stack.data).to(equal(stack), description: detail)
                            expect(machine.gas.memoryGas).to(equal(MemoryGas(numWords: item.words, gasCost: item.expansion)), description: detail)
                            expect(machine.gas.remaining).to(equal(UInt64.max - item.spent), description: detail)

                            gas.returnGas(remaining: machine.gas.remaining)

                            expect(gas.remaining).to(equal(UInt64.max - item.spent), description: detail)
                            expect(gas.spent).to(equal(item.spent), description: detail)
                            expect(gas.memoryGas).to(equal(MemoryGas()), description: detail)
                        }
                    }
                }

                it("returns zero, part or all of a reservation, including at the UInt64 limit") {
                    for returned: UInt64 in [0, 1, 999, 1000] {
                        var gas = Gas(limit: .max)
                        expect(gas.recordCost(cost: 1000)).to(beTrue())
                        gas.returnGas(remaining: returned)

                        expect(gas.remaining).to(equal(UInt64.max - (1000 - returned)))
                    }
                }
            }

            context("recordChildGas(childGas:reason:)") {
                it("settles the remaining gas and signed refund independently for every exit") {
                    let exits: [(Machine.ExitReason, Bool, Bool)] = [
                        (.Success(.Stop), true, true),
                        (.Success(.Return), true, true),
                        (.Revert, true, false),
                        (.Error(.OutOfGas), false, false),
                        (.Fatal(.UnknownBlockHash), false, false),
                    ]
                    for (reason, returnsGas, commits) in exits {
                        for left: UInt64 in [0, 35, 40] {
                            for change: Int64 in [-23, 0, 17] {
                                var parent = Gas(limit: 100)
                                // Prior work costs 15, and the child receives a reservation of 40.
                                expect(parent.recordCost(cost: 55)).to(beTrue())
                                parent.recordRefund(refund: 19)
                                _ = parent.memoryGas.resize(end: 0, length: 64)
                                let memory = parent.memoryGas
                                var child = Gas(limit: 40)
                                expect(child.recordCost(cost: 40 - left)).to(beTrue())
                                child.recordRefund(refund: change)
                                let detail = "reason \(reason), remaining \(left), refund \(change)"

                                parent.recordChildGas(childGas: child, reason: reason)

                                expect(parent.remaining).to(equal(returnsGas ? 45 + left : 45), description: detail)
                                expect(parent.refunded).to(equal(commits ? 19 + change : 19), description: detail)
                                expect(parent.memoryGas).to(equal(memory), description: detail)
                                expect(parent.limit).to(equal(100), description: detail)
                            }
                        }
                    }
                }
            }
        }
    }
}
