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
