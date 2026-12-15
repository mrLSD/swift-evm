@testable import Interpreter
import Nimble
import PrimitiveTypes
import Quick

final class MemoryStateMetadataSpec: QuickSpec {
    override class func spec() {
        describe("MemoryState.Metadata") {
            let addr1 = H160(from: [UInt8](repeating: 0x01, count: 20))
            let addr2 = H160(from: [UInt8](repeating: 0x02, count: 20))
            let key1 = H256(from: [UInt8](repeating: 0xaa, count: 32))
            let storage1 = MemoryState.Storage(address: addr1, index: key1)

            context("Initialization") {
                it("initializes with Berlin hardfork (accessed data enabled)") {
                    let gas = Gas(limit: 1000)
                    let metadata = MemoryState.Metadata(gasometer: gas, hardFork: .Berlin)

                    expect(metadata.accessedData()).toNot(beNil())
                    expect(metadata.isStatic).to(beFalse())
                    expect(metadata.depth).to(beNil())
                }

                it("initializes with Frontier hardfork (accessed data disabled)") {
                    let gas = Gas(limit: 1000)
                    let metadata = MemoryState.Metadata(gasometer: gas, hardFork: .Frontier)

                    expect(metadata.accessedData()).to(beNil())
                }

                it("distinguishes hard forks with identical access journals") {
                    let gas = Gas(limit: 1000)
                    let berlin = MemoryState.Metadata(gasometer: gas, hardFork: .Berlin)
                    let prague = MemoryState.Metadata(gasometer: gas, hardFork: .Prague)

                    expect(berlin).toNot(equal(prague))
                }
            }

            context("spitChild (Nested Calls)") {
                it("increments depth correctly") {
                    let gas = Gas(limit: 5000)
                    let parent = MemoryState.Metadata(gasometer: gas, hardFork: .Berlin)
                    let child = parent.spitChild(gasLimit: 1000, isStatic: false)
                    expect(child.depth).to(equal(0))

                    let grandchild = child.spitChild(gasLimit: 500, isStatic: false)
                    expect(grandchild.depth).to(equal(1))
                }

                it("propagates isStatic flag (sticky)") {
                    let parentStatic = MemoryState.Metadata(gasometer: Gas(limit: 1000), isStatic: true, depth: 1, hardFork: .Istanbul)
                    let child = parentStatic.spitChild(gasLimit: 500, isStatic: false)

                    expect(child.isStatic).to(beTrue()) // true || false = true
                }

                it("gives every descendant the parent's hard fork and an empty journal only from Berlin") {
                    let beforeBerlin = HardFork.allCases.prefix(while: { $0 != .Berlin })
                    let fromBerlin = HardFork.allCases.drop(while: { $0 != .Berlin })
                    expect(beforeBerlin.last).to(equal(.Istanbul))
                    expect(fromBerlin.first).to(equal(.Berlin))

                    for (forks, journal) in [(beforeBerlin, nil), (fromBerlin, MemoryState.Accessed())] {
                        for fork in forks {
                            var parent = MemoryState.Metadata(gasometer: Gas(limit: 1000), hardFork: fork)
                            parent.accessAddress(addr1)
                            let child = parent.spitChild(gasLimit: 100, isStatic: false)
                            let grandchild = child.spitChild(gasLimit: 10, isStatic: false)

                            for frame in [child, grandchild] {
                                expect(frame.hardFork).to(equal(fork), description: "fork \(fork)")
                                expect(frame.accessedData() == journal).to(beTrue(), description: "fork \(fork)")
                            }
                        }
                    }
                }

                it("resets accessed data for child but preserves the structure existence") {
                    let gas = Gas(limit: 5000)
                    var parent = MemoryState.Metadata(gasometer: gas, hardFork: .Berlin)
                    parent.accessAddress(addr1)
                    let child = parent.spitChild(gasLimit: 1000, isStatic: false)

                    expect(child.accessedData()).toNot(beNil())
                    expect(child.accessedData()?.addresses).to(beEmpty())
                }
            }

            context("Swallow (Merging Results)") {
                it("swallowCommit merges gas, refunds and accessed data") {
                    var parentGas = Gas(limit: 5000)
                    _ = parentGas.recordCost(cost: 1000) // 4000 left
                    parentGas.recordRefund(refund: 125)
                    var parent = MemoryState.Metadata(gasometer: parentGas, isStatic: false, depth: 0, hardFork: .Berlin)
                    parent.accessAddress(addr2)
                    parent.accessStorage(address: addr2, key: key1)

                    var childGas = Gas(limit: 1000)
                    _ = childGas.recordCost(cost: 200) // 800 left
                    childGas.recordRefund(refund: -100)
                    var child = MemoryState.Metadata(gasometer: childGas, isStatic: false, depth: 1, hardFork: .Berlin)
                    child.accessAddress(addr1)
                    child.accessStorage(address: addr1, key: key1)

                    parent.swallowCommit(from: child)

                    // Gas: parent_remaining (4000) + child_remaining (800) = 4800
                    expect(parent.gasometer.remaining).to(equal(4800))
                    expect(parent.gasometer.refunded).to(equal(25))
                    expect(parent.accessedData()?.addresses).to(equal([addr1, addr2]))
                    expect(parent.accessedData()?.storage).to(equal([storage1, MemoryState.Storage(address: addr2, index: key1)]))
                }

                it("swallowRevert only merges gas stipend") {
                    var parentGas = Gas(limit: 2000)
                    _ = parentGas.recordCost(cost: 500) // 1500 left
                    parentGas.recordRefund(refund: 25)
                    var parent = MemoryState.Metadata(gasometer: parentGas, isStatic: false, depth: 0, hardFork: .Berlin)
                    parent.accessAddress(addr2)
                    parent.accessStorage(address: addr2, key: key1)

                    var childGas = Gas(limit: 500)
                    _ = childGas.recordCost(cost: 100)
                    childGas.recordRefund(refund: 100)
                    var child = MemoryState.Metadata(gasometer: childGas, isStatic: false, depth: 1, hardFork: .Berlin)
                    child.accessAddress(addr1)
                    child.accessStorage(address: addr1, key: key1)

                    parent.swallowRevert(from: child)

                    expect(parent.gasometer.remaining).to(equal(1900))
                    expect(parent.gasometer.refunded).to(equal(25))
                    expect(parent.accessedData()?.addresses).to(equal([addr2]))
                    expect(parent.accessedData()?.storage).to(equal([MemoryState.Storage(address: addr2, index: key1)]))
                }
            }

            context("recordTransaction") {
                func warmedRoot(_ fork: HardFork, limit: UInt64, spent: UInt64) -> MemoryState.Metadata {
                    var gas = Gas(limit: limit)
                    _ = gas.recordCost(cost: spent)
                    gas.recordRefund(refund: 5)
                    var metadata = MemoryState.Metadata(gasometer: gas, hardFork: fork)
                    metadata.accessAddress(addr1)
                    metadata.accessStorage(address: addr1, key: key1)
                    metadata.addAuthority(authority: addr1, address: addr2)
                    return metadata
                }

                func expectCharge(_ metadata: MemoryState.Metadata, from before: MemoryState.Metadata, remaining: UInt64, floor: UInt64) {
                    let detail = "fork \(before.hardFork), limit \(before.gasometer.limit)"

                    expect(metadata.gasometer.remaining).to(equal(remaining), description: detail)
                    expect(metadata.gasometer.floorGas).to(equal(floor), description: detail)
                    expect(metadata.gasometer.limit).to(equal(before.gasometer.limit), description: detail)
                    expect(metadata.gasometer.refunded).to(equal(before.gasometer.refunded), description: detail)
                    expect(metadata.gasometer.memoryGas).to(equal(before.gasometer.memoryGas), description: detail)
                    expect(metadata.hardFork).to(equal(before.hardFork), description: detail)
                    expect(metadata.isStatic).to(equal(before.isStatic), description: detail)
                    expect(metadata.depth).to(beNil(), description: detail)

                    let journalUnchanged = metadata.accessedData() == before.accessedData()
                    expect(journalUnchanged).to(beTrue(), description: detail)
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
                            var metadata = MemoryState.Metadata(gasometer: Gas(limit: intrinsic), hardFork: fork)
                            let original = metadata
                            let charge = metadata.recordTransaction(cost: cost)

                            expect(charge).to(beSuccess(), description: "fork \(fork)")
                            // Charging for the access list does not warm it. Only the balance and floor change.
                            expectCharge(metadata, from: original, remaining: 0, floor: floor)

                            // Both limits cover the floor. The budget is one gas short either at entry or after a prior charge.
                            var partiallySpent = Gas(limit: intrinsic + 10)
                            _ = partiallySpent.recordCost(cost: 11)
                            partiallySpent.recordRefund(refund: 5)
                            for gas in [Gas(limit: intrinsic - 1), partiallySpent] {
                                let detail = "fork \(fork), limit \(gas.limit), spent \(gas.spent)"
                                var short = MemoryState.Metadata(gasometer: gas, hardFork: fork)
                                let before = short
                                let rejected = short.recordTransaction(cost: cost)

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
                        var root = MemoryState.Metadata(gasometer: Gas(limit: 21000), hardFork: fork)
                        let charge = root.recordTransaction(cost: cost)

                        expect(charge).to(beSuccess(), description: "fork \(fork)")
                        expect(root.gasometer.floorGas).to(equal(0), description: "fork \(fork)")
                        expect(root.gasometer.remaining).to(equal(0), description: "fork \(fork)")
                    }

                    let cases: [(limit: UInt64, remaining: UInt64)] = [(21000, 0), (21001, 1)]
                    for fork in fromPrague {
                        var short = MemoryState.Metadata(gasometer: Gas(limit: 20999), hardFork: fork)
                        let before = short
                        let rejected = short.recordTransaction(cost: cost)
                        expect(rejected).to(beFailure(equal(.OutOfGas)), description: "fork \(fork)")
                        expect(short).to(equal(before), description: "fork \(fork)")

                        for item in cases {
                            let detail = "fork \(fork), limit \(item.limit)"
                            var root = MemoryState.Metadata(gasometer: Gas(limit: item.limit), hardFork: fork)
                            let charge = root.recordTransaction(cost: cost)

                            expect(charge).to(beSuccess(), description: detail)
                            expect(root.gasometer.floorGas).to(equal(21000), description: detail)
                            expect(root.gasometer.remaining).to(equal(item.remaining), description: detail)
                        }
                    }
                }

                it("charges every authorization before any refund") {
                    let forks = HardFork.allCases.drop(while: { $0 != .Prague })
                    expect(forks.first).to(equal(.Prague))

                    for fork in forks {
                        var root = MemoryState.Metadata(gasometer: Gas(limit: 100_000), hardFork: fork)
                        let cost = GasCost.callTransactionCost(data: [], accessList: [], authorizationCount: 2)
                        let charge = root.recordTransaction(cost: cost)
                        let budget = root.calcGasLimitAndRecord(targetGas: 100_000)

                        // The base 21000 and two authorizations at 25000 leave 29000 for execution.
                        expect(charge).to(beSuccess(), description: "fork \(fork)")
                        expect(root.gasometer.floorGas).to(equal(21000), description: "fork \(fork)")
                        expect(root.gasometer.refunded).to(equal(0), description: "fork \(fork)")
                        expect(budget).to(equal(29000), description: "fork \(fork)")
                    }
                }

                it("changes only the remaining gas and floor on success") {
                    let forks = HardFork.allCases.drop(while: { $0 != .Prague })
                    expect(forks.first).to(equal(.Prague))
                    let list = [AccessListItem(address: addr2, storageKeys: [.ZERO])]

                    for fork in forks {
                        var metadata = warmedRoot(fork, limit: 100_000, spent: 7)
                        let before = metadata
                        let cost = GasCost.callTransactionCost(data: [0, 1], accessList: list, authorizationCount: 1)
                        let charge = metadata.recordTransaction(cost: cost)

                        // 21000 + 4 + 16 + 2400 + 1900 + 25000. The refund and the journal stay as they were.
                        expect(charge).to(beSuccess(), description: "fork \(fork)")
                        expectCharge(metadata, from: before, remaining: 49673, floor: 21050)
                    }
                }

                it("checks the calldata floor against the limit and reserves only the regular intrinsic gas") {
                    let forks = HardFork.allCases.drop(while: { $0 != .Prague })
                    expect(forks.first).to(equal(.Prague))

                    // 0xFF and 0x00 cost 20 regular gas and 50 floor gas. A prior charge distinguishes
                    // the transaction limit from the available gas when checking the floor.
                    for fork in forks {
                        var gas = Gas(limit: 21050)
                        _ = gas.recordCost(cost: 10)
                        gas.recordRefund(refund: 5)
                        var root = MemoryState.Metadata(gasometer: gas, hardFork: fork)
                        let cost = GasCost.callTransactionCost(data: [0xFF, 0], accessList: [], authorizationCount: 0)
                        let charge = root.recordTransaction(cost: cost)

                        expect(charge).to(beSuccess(), description: "fork \(fork)")
                        expect(root.gasometer.floorGas).to(equal(21050), description: "fork \(fork)")
                        expect(root.gasometer.remaining).to(equal(20), description: "fork \(fork)")
                        expect(root.gasometer.refunded).to(equal(5), description: "fork \(fork)")
                    }
                }

                it("applies the calldata floor to the limit only from Prague") {
                    let beforePrague = HardFork.allCases.prefix(while: { $0 != .Prague })
                    let fromPrague = HardFork.allCases.drop(while: { $0 != .Prague })
                    expect(beforePrague.last).to(equal(.Cancun))
                    expect(fromPrague.first).to(equal(.Prague))

                    // One zero byte costs 21004. From Prague its floor of 21010 exceeds this limit.
                    for fork in beforePrague {
                        var root = MemoryState.Metadata(gasometer: Gas(limit: 21004), hardFork: fork)
                        let cost = GasCost.callTransactionCost(data: [0], accessList: [], authorizationCount: 0)
                        let charge = root.recordTransaction(cost: cost)

                        expect(charge).to(beSuccess(), description: "fork \(fork)")
                        expect(root.gasometer.floorGas).to(equal(0), description: "fork \(fork)")
                        expect(root.gasometer.remaining).to(equal(0), description: "fork \(fork)")
                    }

                    for fork in fromPrague {
                        var root = MemoryState.Metadata(gasometer: Gas(limit: 21004), hardFork: fork)
                        let cost = GasCost.callTransactionCost(data: [0], accessList: [], authorizationCount: 0)
                        let charge = root.recordTransaction(cost: cost)

                        expect(charge).to(beFailure(equal(.OutOfGas)), description: "fork \(fork)")
                        expect(root.gasometer.remaining).to(equal(21004), description: "fork \(fork)")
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
                            var short = MemoryState.Metadata(gasometer: Gas(limit: item.floor - 1), hardFork: fork)
                            let before = short
                            let cost = GasCost.callTransactionCost(data: item.data, accessList: item.list, authorizationCount: item.authorizations)
                            let rejected = short.recordTransaction(cost: cost)

                            expect(rejected).to(beFailure(equal(.OutOfGas)), description: detail)
                            expect(short).to(equal(before), description: detail)

                            var root = MemoryState.Metadata(gasometer: Gas(limit: item.floor), hardFork: fork)
                            let charge = root.recordTransaction(cost: cost)

                            expect(charge).to(beSuccess(), description: detail)
                            expect(root.gasometer.floorGas).to(equal(item.floor), description: detail)
                            expect(root.gasometer.remaining).to(equal(item.remaining), description: detail)
                        }
                    }
                }

                it("preserves the gasometer and access journal when the limit or remaining gas is insufficient") {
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
                            var root = warmedRoot(fork, limit: item.limit, spent: item.spent)
                            let before = root
                            let cost = GasCost.callTransactionCost(data: [0xFF, 0], accessList: [], authorizationCount: 0)
                            let charge = root.recordTransaction(cost: cost)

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
                        var root = MemoryState.Metadata(gasometer: Gas(limit: .max), hardFork: fork)
                        let cost = GasCost.callTransactionCost(data: [], accessList: [], authorizationCount: 737_869_762_948_381)
                        let charge = root.recordTransaction(cost: cost)

                        expect(charge).to(beSuccess(), description: "fork \(fork)")
                        expect(root.gasometer.floorGas).to(equal(21000), description: "fork \(fork)")
                        expect(root.gasometer.remaining).to(equal(5615), description: "fork \(fork)")
                    }
                }
            }

            context("recordAuthorityRefund") {
                it("adds the refund for each qualifying entry without changing the execution budget") {
                    let cases: [(count: Int, credit: Int64)] = [(0, 0), (1, 12500), (3, 37500)]
                    for initial: Int64 in [-50, 50] {
                        for item in cases {
                            var gas = Gas(limit: 1000)
                            _ = gas.recordCost(cost: 400)
                            gas.recordRefund(refund: initial)
                            var metadata = MemoryState.Metadata(gasometer: gas, hardFork: .Prague)
                            let detail = "initial refund \(initial), qualifying entries \(item.count)"

                            metadata.recordAuthorityRefund(refundedAccounts: item.count)

                            expect(metadata.gasometer.refunded).to(equal(initial + item.credit), description: detail)
                            expect(metadata.gasometer.remaining).to(equal(600), description: detail)
                            expect(metadata.gasometer.limit).to(equal(1000), description: detail)
                        }
                    }
                }
            }

            context("calcGasLimitAndRecord") {
                it("reserves the smaller of the target and the remaining gas and charges it") {
                    let cases: [(remaining: UInt64, targetGas: UInt64, reserved: UInt64, left: UInt64)] = [
                        (0, 0, 0, 0),
                        (0, 1, 0, 0),
                        (100, 0, 0, 100),
                        (100, 40, 40, 60),
                        (100, 100, 100, 0),
                        (100, 101, 100, 0),
                        (UInt64.max, UInt64.max, UInt64.max, 0),
                        (79_000, 100_000, 79_000, 0),
                    ]
                    for c in cases {
                        var metadata = MemoryState.Metadata(gasometer: Gas(limit: c.remaining), hardFork: .Berlin)
                        let reserved = metadata.calcGasLimitAndRecord(targetGas: c.targetGas)
                        let detail = "remaining \(c.remaining), target \(c.targetGas)"

                        expect(reserved).to(equal(c.reserved), description: detail)
                        expect(metadata.gasometer.remaining).to(equal(c.left), description: detail)
                    }
                }

                it("reserves each call from what the previous one left") {
                    var metadata = MemoryState.Metadata(gasometer: Gas(limit: 100), hardFork: .Berlin)

                    let first = metadata.calcGasLimitAndRecord(targetGas: 30)
                    expect(first).to(equal(30))
                    expect(metadata.gasometer.remaining).to(equal(70))

                    let second = metadata.calcGasLimitAndRecord(targetGas: 90)
                    expect(second).to(equal(70))
                    expect(metadata.gasometer.remaining).to(equal(0))
                }

                it("changes nothing but the remaining gas") {
                    for refund: Int64 in [50, -50] {
                        var gas = Gas(limit: 1000)
                        _ = gas.recordCost(cost: 400)
                        _ = gas.memoryGas.resize(end: 0, length: 64)
                        gas.recordRefund(refund: refund)
                        var metadata = MemoryState.Metadata(gasometer: gas, isStatic: true, depth: 3, hardFork: .Berlin)
                        metadata.accessAddress(addr1)
                        let before = metadata

                        let reserved = metadata.calcGasLimitAndRecord(targetGas: 100)
                        expect(reserved).to(equal(100))
                        expect(metadata.gasometer.remaining).to(equal(500))
                        expect(metadata.gasometer.limit).to(equal(1000))
                        expect(metadata.gasometer.refunded).to(equal(refund))
                        expect(metadata.gasometer.memoryGas.gasCost).to(equal(6))
                        expect(metadata.gasometer.memoryGas).to(equal(before.gasometer.memoryGas))
                        expect(metadata.isStatic).to(beTrue())
                        expect(metadata.depth).to(equal(3))
                        expect(metadata.accessedData()).to(equal(before.accessedData()))
                        expect(metadata.accessedData()?.addresses).to(contain(addr1))
                    }
                }

                it("does not depend on the hard fork or on the presence of the access journal") {
                    for fork in HardFork.allCases {
                        var metadata = MemoryState.Metadata(gasometer: Gas(limit: 104), hardFork: fork)
                        metadata.accessAddress(addr1)
                        let journal = metadata.accessedData()

                        let reserved = metadata.calcGasLimitAndRecord(targetGas: 40)
                        expect(reserved).to(equal(40), description: "fork \(fork)")
                        expect(metadata.gasometer.remaining).to(equal(64), description: "fork \(fork)")

                        // The EIP-150 cap for a nested call would leave one of these 64 gas behind.
                        let rest = metadata.calcGasLimitAndRecord(targetGas: 65)
                        expect(rest).to(equal(64), description: "fork \(fork)")
                        expect(metadata.gasometer.remaining).to(equal(0), description: "fork \(fork)")
                        if let journal {
                            expect(metadata.accessedData()).to(equal(journal), description: "fork \(fork)")
                        } else {
                            expect(metadata.accessedData()).to(beNil(), description: "fork \(fork)")
                        }
                    }
                }
            }

            context("Access dataw Management") {
                it("manages authority (EIP-7702)") {
                    var metadata = MemoryState.Metadata(gasometer: Gas(limit: 1000), hardFork: .Berlin)
                    metadata.addAuthority(authority: addr1, address: addr2)

                    expect(metadata.accessedData()?.isAuthority(addr1)).to(beTrue())
                    expect(metadata.accessedData()?.getAuthorityTarget(addr1)).to(equal(addr2))

                    metadata.removeAuthority(addr1)
                    expect(metadata.accessedData()?.isAuthority(addr1)).to(beFalse())
                }

                it("records storage access") {
                    var metadata = MemoryState.Metadata(gasometer: Gas(limit: 1000), hardFork: .Berlin)
                    metadata.accessStorage(address: addr1, key: key1)

                    expect(metadata.accessedData()?.storage).to(contain(storage1))
                }

                it("records multiple addresses via iterator") {
                    var metadata = MemoryState.Metadata(gasometer: Gas(limit: 1000), hardFork: .Berlin)
                    var iterator = [addr1, addr2].makeIterator()
                    metadata.accessAddresses(&iterator)

                    expect(metadata.accessedData()?.addresses).to(contain([addr1, addr2]))
                }

                it("reads a sequence of addresses only when the fork has an access journal") {
                    let beforeBerlin = HardFork.allCases.prefix(while: { $0 != .Berlin })
                    for fork in HardFork.allCases {
                        var reads: [H160] = []
                        let addresses = [addr2, addr2].lazy.map { address in
                            reads.append(address)
                            return address
                        }
                        var metadata = MemoryState.Metadata(gasometer: Gas(limit: 1000), hardFork: fork)
                        metadata.accessAddress(addr1)
                        metadata.accessAddresses(addresses)

                        if beforeBerlin.contains(fork) {
                            expect(reads).to(beEmpty(), description: "fork \(fork)")
                            expect(metadata.accessedData()).to(beNil(), description: "fork \(fork)")
                        } else {
                            expect(reads).to(equal([addr2, addr2]), description: "fork \(fork)")
                            expect(metadata.accessedData()?.addresses).to(equal(Set([addr1, addr2])), description: "fork \(fork)")
                        }
                    }
                }
            }

            context("Additional coverage for accessStorages and swallowCommit") {
                let key2 = H256(from: [UInt8](repeating: 0xbb, count: 32))
                let storage2 = MemoryState.Storage(address: addr2, index: key2)

                it("records multiple storage slots via iterator using accessStorages") {
                    var metadata = MemoryState.Metadata(gasometer: Gas(limit: 1000), hardFork: .Berlin)
                    var iterator = [storage1, storage2].makeIterator()

                    metadata.accessStorages(&iterator)

                    let accessed = metadata.accessedData()
                    expect(accessed?.storage).to(contain([storage1, storage2]))
                    expect(accessed?.storage.count).to(equal(2))
                }

                it("swallowCommit keeps a parent without a journal as it is and still returns gas and refund") {
                    var parentGas = Gas(limit: 5000)
                    _ = parentGas.recordCost(cost: 1000)
                    var parent = MemoryState.Metadata(gasometer: parentGas, hardFork: .Istanbul)

                    var childGas = Gas(limit: 1000)
                    _ = childGas.recordCost(cost: 400)
                    childGas.recordRefund(refund: 10)
                    var child = MemoryState.Metadata(gasometer: childGas, isStatic: false, depth: 0, hardFork: .Berlin)
                    child.accessAddress(addr1)
                    child.accessStorage(address: addr1, key: key1)

                    parent.swallowCommit(from: child)

                    expect(parent.accessedData()).to(beNil())
                    expect(parent.hardFork).to(equal(.Istanbul))
                    expect(parent.gasometer.remaining).to(equal(4600))
                    expect(parent.gasometer.refunded).to(equal(10))
                }

                it("swallowCommit keeps the parent's journal when the child has none") {
                    var parent = MemoryState.Metadata(gasometer: Gas(limit: 5000), hardFork: .Berlin)
                    parent.accessAddress(addr1)
                    let journal = parent.accessedData()
                    let child = MemoryState.Metadata(gasometer: Gas(limit: 0), isStatic: false, depth: 0, hardFork: .Istanbul)

                    parent.swallowCommit(from: child)

                    expect(journal).toNot(beNil())
                    expect(parent.accessedData() == journal).to(beTrue())
                }

                it("swallowCommit: branch where both parent and child accessed are present") {
                    var parent = MemoryState.Metadata(gasometer: Gas(limit: 5000), hardFork: .Berlin)
                    parent.accessAddress(addr1)

                    var child = MemoryState.Metadata(gasometer: Gas(limit: 1000), hardFork: .Berlin)
                    child.accessAddress(addr2)

                    parent.swallowCommit(from: child)

                    expect(parent.accessedData()?.addresses).to(contain([addr1, addr2]))
                }
            }
        }
    }
}
