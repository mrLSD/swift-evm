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
                    expect(gas.spent).to(equal(UInt64(0)))
                }

                it("initializes correctly without remaining gas") {
                    let limit: UInt64 = 1000
                    let gas = Gas(withoutRemain: limit)

                    expect(gas.limit).to(equal(limit))
                    expect(gas.remaining).to(equal(UInt64(0)))
                    expect(gas.refunded).to(equal(0))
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
                it("success") {
                    let size = 70
                    let multiple = 10
                    let numWord = 3
                    let expected = UInt64(numWord * multiple)
                    guard let res = GasCost.costPerWord(size: size, multiple: multiple) else {
                        fail("Expected non-nil result")
                        return
                    }
                    expect(res).to(equal(expected))
                }

                it("overflow") {
                    let size = 70
                    let multiple = Int.max

                    let res = GasCost.costPerWord(size: size, multiple: multiple)
                    expect(res).to(beNil())
                }
            }

            context("veryLowCopy") {
                it("success") {
                    let size = 33
                    // VERYLOW + numWords * VERYLOW
                    let expected: UInt64 = 3 + 2 * 3

                    let res = GasCost.veryLowCopy(size: size)
                    expect(res).to(equal(expected))
                }

                it("check max size not overflow") {
                    let size = Int.max
                    let cost = GasCost.costPerWord(size: size, multiple: 3)!
                    let expected: UInt64 = 3 + UInt64(cost)

                    let res = GasCost.veryLowCopy(size: size)
                    expect(res).to(equal(expected))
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
                    expect(m.gas.remaining).to(equal((UInt64(1) << 24) - GasConstant.VERYLOW))
                }

                it("overflows for Int.max") {
                    let numWords: Int = Memory.numWords(Int.max)

                    let (res, overflow) = GasCost.memoryGas(numWords: numWords)
                    expect(overflow).to(beTrue())
                    expect(res).to(equal(UInt64(0)))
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

                it("overflow for numWords") {
                    var gas = Gas(limit: 1024)
                    let res = gas.memoryGas.resize(end: Int.max / 2 - 1, length: Int.max / 2 - 1)
                    expect(res).to(beFailure { error in
                        expect(error).to(matchError(Machine.ExitError.OutOfGas))
                    })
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

            context("recordStipend(stipend:)") {
                it("successfully records stipend within the gas limit") {
                    var gas = Gas(limit: 1000)
                    _ = gas.recordCost(cost: 500) // remaining = 500
                    gas.recordStipend(stipend: 200)

                    expect(gas.remaining).to(equal(700))
                }

                it("reaches exactly the limit when stipend matches spent gas") {
                    var gas = Gas(limit: 1000)
                    _ = gas.recordCost(cost: 300) // remaining = 700
                    gas.recordStipend(stipend: 300)

                    expect(gas.remaining).to(equal(1000))
                }

                it("clamps to gas limit when stipend exceeds available headroom") {
                    var gas = Gas(limit: 1000)
                    _ = gas.recordCost(cost: 200) // remaining = 800
                    gas.recordStipend(stipend: 500) // 800 + 500 = 1300 (> 1000)

                    expect(gas.remaining).to(equal(1000))
                }

                it("handles zero stipend correctly") {
                    var gas = Gas(limit: 1000)
                    _ = gas.recordCost(cost: 100) // remaining = 900
                    gas.recordStipend(stipend: 0)

                    expect(gas.remaining).to(equal(900))
                }

                it("handles UInt64 overflow by clamping to limit") {
                    var gas = Gas(limit: 1000)
                    _ = gas.recordCost(cost: 1) // remaining = 999
                    // 999 + UInt64.max will trigger overflow
                    gas.recordStipend(stipend: UInt64.max)

                    expect(gas.remaining).to(equal(1000))
                }

                it("does not change remaining if it is already at limit") {
                    var gas = Gas(limit: 500)
                    // remaining is already 500 (at limit)
                    gas.recordStipend(stipend: 100)

                    expect(gas.remaining).to(equal(500))
                }

                it("clamps to limit if stipend is extremely large and remaining is low") {
                    var gas = Gas(limit: 100)
                    _ = gas.recordCost(cost: 100) // remaining = 0
                    gas.recordStipend(stipend: UInt64.max)

                    expect(gas.remaining).to(equal(100))
                }
            }
        }
    }
}
