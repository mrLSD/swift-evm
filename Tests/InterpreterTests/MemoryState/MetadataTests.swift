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
                    let metadata = MemoryState.Metadata(hardFork: .Berlin)

                    expect(metadata.accessedData()).toNot(beNil())
                    expect(metadata.isStatic).to(beFalse())
                    expect(metadata.depth).to(beNil())
                }

                it("initializes with Frontier hardfork (accessed data disabled)") {
                    let metadata = MemoryState.Metadata(hardFork: .Frontier)

                    expect(metadata.accessedData()).to(beNil())
                }

                it("distinguishes hard forks with identical access journals") {
                    let berlin = MemoryState.Metadata(hardFork: .Berlin)
                    let prague = MemoryState.Metadata(hardFork: .Prague)

                    expect(berlin).toNot(equal(prague))
                }
            }

            context("spitChild (Nested Calls)") {
                it("increments depth correctly") {
                    let parent = MemoryState.Metadata(hardFork: .Berlin)
                    let child = parent.spitChild(isStatic: false)
                    expect(child.depth).to(equal(0))

                    let grandchild = child.spitChild(isStatic: false)
                    expect(grandchild.depth).to(equal(1))
                }

                it("propagates isStatic flag (sticky)") {
                    let parentStatic = MemoryState.Metadata(isStatic: true, depth: 1, hardFork: .Istanbul)
                    let child = parentStatic.spitChild(isStatic: false)

                    expect(child.isStatic).to(beTrue()) // true || false = true
                }

                it("gives every descendant the parent's hard fork and an empty journal only from Berlin") {
                    let beforeBerlin = HardFork.allCases.prefix(while: { $0 != .Berlin })
                    let fromBerlin = HardFork.allCases.drop(while: { $0 != .Berlin })
                    expect(beforeBerlin.last).to(equal(.Istanbul))
                    expect(fromBerlin.first).to(equal(.Berlin))

                    for (forks, journal) in [(beforeBerlin, nil), (fromBerlin, MemoryState.Accessed())] {
                        for fork in forks {
                            var parent = MemoryState.Metadata(hardFork: fork)
                            parent.accessAddress(addr1)
                            let child = parent.spitChild(isStatic: false)
                            let grandchild = child.spitChild(isStatic: false)

                            for frame in [child, grandchild] {
                                expect(frame.hardFork).to(equal(fork), description: "fork \(fork)")
                                expect(frame.accessedData() == journal).to(beTrue(), description: "fork \(fork)")
                            }
                        }
                    }
                }

                it("resets accessed data for child but preserves the structure existence") {
                    var parent = MemoryState.Metadata(hardFork: .Berlin)
                    parent.accessAddress(addr1)
                    let child = parent.spitChild(isStatic: false)

                    expect(child.accessedData()).toNot(beNil())
                    expect(child.accessedData()?.addresses).to(beEmpty())
                }
            }

            context("Swallow (Merging Results)") {
                it("swallowCommit merges accessed data") {
                    var parent = MemoryState.Metadata(isStatic: false, depth: 0, hardFork: .Berlin)
                    parent.accessAddress(addr2)
                    parent.accessStorage(address: addr2, key: key1)

                    var child = MemoryState.Metadata(isStatic: false, depth: 1, hardFork: .Berlin)
                    child.accessAddress(addr1)
                    child.accessStorage(address: addr1, key: key1)

                    parent.swallowCommit(from: child)

                    expect(parent.accessedData()?.addresses).to(equal([addr1, addr2]))
                    expect(parent.accessedData()?.storage).to(equal([storage1, MemoryState.Storage(address: addr2, index: key1)]))
                }
            }

            context("Access data management") {
                it("manages authority (EIP-7702)") {
                    var metadata = MemoryState.Metadata(hardFork: .Berlin)
                    metadata.addAuthority(authority: addr1, address: addr2)

                    expect(metadata.accessedData()?.isAuthority(addr1)).to(beTrue())
                    expect(metadata.accessedData()?.getAuthorityTarget(addr1)).to(equal(addr2))

                    metadata.removeAuthority(addr1)
                    expect(metadata.accessedData()?.isAuthority(addr1)).to(beFalse())
                }

                it("records storage access") {
                    var metadata = MemoryState.Metadata(hardFork: .Berlin)
                    metadata.accessStorage(address: addr1, key: key1)

                    expect(metadata.accessedData()?.storage).to(contain(storage1))
                }

                it("records multiple addresses via iterator") {
                    var metadata = MemoryState.Metadata(hardFork: .Berlin)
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
                        var metadata = MemoryState.Metadata(hardFork: fork)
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
                    var metadata = MemoryState.Metadata(hardFork: .Berlin)
                    var iterator = [storage1, storage2].makeIterator()

                    metadata.accessStorages(&iterator)

                    let accessed = metadata.accessedData()
                    expect(accessed?.storage).to(contain([storage1, storage2]))
                    expect(accessed?.storage.count).to(equal(2))
                }

                it("swallowCommit keeps a parent without a journal unchanged") {
                    var parent = MemoryState.Metadata(hardFork: .Istanbul)
                    var child = MemoryState.Metadata(isStatic: false, depth: 0, hardFork: .Berlin)
                    child.accessAddress(addr1)
                    child.accessStorage(address: addr1, key: key1)

                    parent.swallowCommit(from: child)

                    expect(parent.accessedData()).to(beNil())
                    expect(parent.hardFork).to(equal(.Istanbul))
                }

                it("swallowCommit keeps the parent's journal when the child has none") {
                    var parent = MemoryState.Metadata(hardFork: .Berlin)
                    parent.accessAddress(addr1)
                    let journal = parent.accessedData()
                    let child = MemoryState.Metadata(isStatic: false, depth: 0, hardFork: .Istanbul)

                    parent.swallowCommit(from: child)

                    expect(journal).toNot(beNil())
                    expect(parent.accessedData() == journal).to(beTrue())
                }

                it("swallowCommit: branch where both parent and child accessed are present") {
                    var parent = MemoryState.Metadata(hardFork: .Berlin)
                    parent.accessAddress(addr1)

                    var child = MemoryState.Metadata(hardFork: .Berlin)
                    child.accessAddress(addr2)

                    parent.swallowCommit(from: child)

                    expect(parent.accessedData()?.addresses).to(contain([addr1, addr2]))
                }
            }
        }
    }
}
