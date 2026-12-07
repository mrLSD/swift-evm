@testable import Interpreter
import Nimble
import PrimitiveTypes
import Quick

final class AccessListItemSpec: QuickSpec {
    override class func spec() {
        describe("AccessListItem (EIP-2930)") {
            let account = H160(from: [UInt8](repeating: 0xA1, count: 20))
            let other = H160(from: [UInt8](repeating: 0xB2, count: 20))
            let key1 = H256(from: U256(from: 1))
            let key2 = H256(from: U256(from: 2))

            context("initialization") {
                it("stores the address and the storage keys as given") {
                    let item = AccessListItem(address: account, storageKeys: [key2, key1, key1])

                    expect(item.address).to(equal(account))
                    expect(item.storageKeys).to(equal([key2, key1, key1]))
                }

                it("accepts an entry without storage keys") {
                    let item = AccessListItem(address: account, storageKeys: [])

                    expect(item.address).to(equal(account))
                    expect(item.storageKeys).to(beEmpty())
                }

                it("holds the zero and maximum address and key") {
                    let lowest = AccessListItem(address: .ZERO, storageKeys: [.ZERO])
                    let highest = AccessListItem(address: .MAX, storageKeys: [.MAX])

                    expect(lowest.address).to(equal(H160.ZERO))
                    expect(lowest.storageKeys).to(equal([H256.ZERO]))
                    expect(highest.address).to(equal(H160.MAX))
                    expect(highest.storageKeys).to(equal([H256.MAX]))
                }
            }

            context("equality") {
                let item = AccessListItem(address: account, storageKeys: [key1, key2, .MAX])

                it("equals an entry with the same address and the same keys in the same order") {
                    expect(item).to(equal(AccessListItem(address: account, storageKeys: [key1, key2, .MAX])))
                }

                it("differs when the address differs") {
                    expect(item).toNot(equal(AccessListItem(address: other, storageKeys: [key1, key2, .MAX])))
                }

                it("differs when the first, a middle or the last key differs") {
                    expect(item).toNot(equal(AccessListItem(address: account, storageKeys: [.ZERO, key2, .MAX])))
                    expect(item).toNot(equal(AccessListItem(address: account, storageKeys: [key1, .ZERO, .MAX])))
                    expect(item).toNot(equal(AccessListItem(address: account, storageKeys: [key1, key2, .ZERO])))
                }

                it("differs when the key order, a repetition or the key count differs") {
                    expect(item).toNot(equal(AccessListItem(address: account, storageKeys: [key2, key1, .MAX])))
                    expect(item).toNot(equal(AccessListItem(address: account, storageKeys: [key1, key2, .MAX, .MAX])))
                    expect(item).toNot(equal(AccessListItem(address: account, storageKeys: [key1, key2])))
                    expect(item).toNot(equal(AccessListItem(address: account, storageKeys: [])))
                }

                it("compares access lists entry by entry, in order") {
                    let unlisted = AccessListItem(address: other, storageKeys: [])
                    let accessList = [item, unlisted]

                    expect(accessList).to(equal([item, unlisted]))
                    expect(accessList).toNot(equal([unlisted, item]))
                    expect(accessList).toNot(equal([item]))
                    expect(accessList).toNot(equal([item, unlisted, unlisted]))
                }
            }

            context("usage") {
                it("lets a host transaction derive equality and sendability from its access list") {
                    struct HostTransaction: Equatable, Sendable {
                        let recipient: H160
                        let accessList: [AccessListItem]
                    }

                    func sent<Value: Sendable>(_ value: Value) -> Value {
                        value
                    }

                    let transaction = HostTransaction(recipient: other, accessList: [.init(address: account, storageKeys: [key1])])
                    let sameAccessList = HostTransaction(recipient: other, accessList: [.init(address: account, storageKeys: [key1])])
                    let otherAccessList = HostTransaction(recipient: other, accessList: [.init(address: account, storageKeys: [key2])])

                    expect(sent(transaction)).to(equal(sameAccessList))
                    expect(sent(transaction.accessList)).to(equal(sameAccessList.accessList))
                    expect(transaction).toNot(equal(otherAccessList))
                }

                it("warms each listed address and key when the executor receives the access list") {
                    let forks = HardFork.allCases.drop(while: { $0 != .Berlin })
                    expect(forks.first).to(equal(.Berlin))

                    for fork in forks {
                        let state = MemoryState(gasLimit: 0, backend: MockBackend(), hardFork: fork)
                        let accessList = [
                            AccessListItem(address: account, storageKeys: [key1, key2]),
                            AccessListItem(address: other, storageKeys: []),
                        ]
                        Executor(state: state).warmAddressesAndStorage(caller: TestHandler.address1, address: TestHandler.address2, accessList: accessList)
                        let detail = "fork \(fork)"

                        expect(state.isCold(account)).to(beFalse(), description: detail)
                        expect(state.isCold(other)).to(beFalse(), description: detail)
                        expect(state.isStorageCold(address: account, key: key1)).to(beFalse(), description: detail)
                        expect(state.isStorageCold(address: account, key: key2)).to(beFalse(), description: detail)
                        expect(state.isStorageCold(address: other, key: key1)).to(beTrue(), description: detail)
                    }
                }
            }
        }
    }
}
