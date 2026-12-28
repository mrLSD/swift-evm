import EVMCrypto
import Foundation
@testable import Interpreter
import Nimble
import PrimitiveTypes
import Quick

// MARK: - Mock Backend

final class MockBackend: Backend {
    var accounts: [H160: BasicAccount] = [:]
    var existsRequests: [H160] = []
    var basicRequests: [H160] = []
    var coinbaseRequests = 0
    var difficultyRequests = 0
    var randomnessRequests = 0
    var codes: [H160: [UInt8]] = [:]
    var codeHashes: [H160: H256] = [:]
    var codeRequests: [H160] = []
    var onCodeRead: ((H160) -> Void)?
    var codeHashRequests: [H160] = []
    var hasCodeRequests: [H160] = []
    var storages: [H160: [H256: H256]] = [:]
    var storageRequests = 0
    var randomness: H256? = H256(from: U256(from: 22))
    var blobHashes: [UInt: U256] = [0: U256(from: 601)]

    let sender = H160(from: [UInt8](repeating: 0x0a, count: 20))
    let address1 = H160(from: [UInt8](repeating: 0x01, count: 20))
    let coinBase = H160(from: [UInt8](repeating: 0x0b, count: 20))
    let storageKey1 = H256(from: U256(from: 10).toBigEndian)

    init() {
        accounts[sender] = BasicAccount(balance: U256(from: 3003), nonce: 10)
        codes[sender] = [10, 20, 30]
        storages[sender] = [storageKey1: H256(from: U256(from: 555))]
    }

    func gasPrice() -> U256 {
        U256(from: 333)
    }

    func origin() -> H160 {
        sender
    }

    func blockHash(number: U256) -> H256? {
        number == U256.ZERO ? H256(from: U256(from: 100).toBigEndian) : nil
    }

    func blockNumber() -> U256 {
        U256(from: 1000)
    }

    func blockCoinbase() -> H160 {
        coinbaseRequests += 1
        return coinBase
    }

    func blockTimestamp() -> U256 {
        U256(from: 1234567890)
    }

    func blockDifficulty() -> U256 {
        difficultyRequests += 1
        return U256(from: 999)
    }

    func blockRandomness() -> H256? {
        randomnessRequests += 1
        return randomness
    }

    func blockGasLimit() -> U256 {
        U256(from: 8000000)
    }

    func blockBaseFeePerGas() -> U256 {
        U256(from: 300)
    }

    func chainId() -> U256 {
        U256(from: 1)
    }

    func blobGasPrice() -> U128 {
        U128(from: 410)
    }

    func getBlobHash(index: UInt) -> U256? {
        blobHashes[index]
    }

    func exists(address: H160) -> Bool {
        existsRequests.append(address)
        return accounts[address] != nil || codes[address] != nil || codeHashes[address] != nil || storages[address] != nil
    }

    func basic(address: H160) -> BasicAccount {
        basicRequests.append(address)
        return accounts[address] ?? BasicAccount.default
    }

    func code(address: H160) -> [UInt8] {
        codeRequests.append(address)
        onCodeRead?(address)
        return codes[address] ?? []
    }

    func codeHash(address: H160) -> H256 {
        codeHashRequests.append(address)
        if let hash = codeHashes[address] {
            return hash
        }
        let bytes = codes[address] ?? []
        guard !bytes.isEmpty else {
            return .KECCAK_EMPTY
        }
        return bytes.withUnsafeBytes { Keccak256.hash($0) }
    }

    func hasCode(address: H160) -> Bool {
        hasCodeRequests.append(address)
        if let hash = codeHashes[address] {
            return hash != .KECCAK_EMPTY
        }
        return codes[address]?.isEmpty == false
    }

    func storage(address: H160, index: H256) -> H256 {
        storageRequests += 1
        return storages[address]?[index] ?? H256.ZERO
    }

    func isEmptyStorage(address: H160) -> Bool {
        storages[address]?.isEmpty ?? true
    }

    func originalStorage(address: H160, index: H256) -> H256 {
        storage(address: address, index: index)
    }
}

// MARK: - Tests

final class MemoryStateSpec: QuickSpec {
    override class func spec() {
        describe("MemoryState") {
            context("EIP-7702 authority code") {
                let a = H160(from: [UInt8](repeating: 0x11, count: 20))
                let b = H160(from: [UInt8](repeating: 0x22, count: 20))
                let marker: [UInt8] = [0xef, 0x01, 0x00] + b.BYTES

                it("agrees with isEmpty for authority fields from the backend, journal and parent") {
                    func check(_ state: MemoryState, empty: Bool, _ detail: String) {
                        let basic = state.basic(address: a)
                        let code = state.code(address: a)
                        expect(Executor.isAuthorityAccountEmpty(basic: basic, code: code)).to(equal(empty), description: detail)
                        expect(state.isEmpty(address: a)).to(equal(empty), description: detail)
                    }

                    let accounts: [(basic: BasicAccount, emptyWithoutCode: Bool)] = [
                        (.default, true),
                        (.init(balance: U256(from: 1), nonce: 0), false),
                        (.init(balance: .ZERO, nonce: 1), false),
                        (.init(balance: U256(from: 1), nonce: 1), false),
                    ]
                    let codes: [[UInt8]] = [[], marker, [0x00]]
                    for fork in HardFork.allCases {
                        let absent = MemoryState(backend: MockBackend(), hardFork: fork)
                        check(absent, empty: true, "fork \(fork), absent")
                        for item in accounts {
                            for code in codes {
                                let detail = "fork \(fork), \(item.basic), code \(code)"
                                let empty = item.emptyWithoutCode && code.isEmpty
                                let backend = MockBackend()
                                backend.accounts[a] = item.basic
                                backend.codes[a] = code
                                let state = MemoryState(backend: backend, hardFork: fork)
                                check(state, empty: empty, "\(detail), backend")

                                // A touch copies only the basic fields. Clearing the code then shadows the backend.
                                state.touch(address: a)
                                check(state, empty: empty, "\(detail), touched")
                                state.setCode(address: a, code: [])
                                check(state, empty: item.emptyWithoutCode, "\(detail), cleared")

                                let local = MemoryState(backend: MockBackend(), hardFork: fork)
                                local.setCode(address: a, code: code)
                                local.deposit(address: a, value: item.basic.balance)
                                if item.basic.nonce == 1 {
                                    _ = local.incNonce(address: a)
                                }
                                check(local, empty: empty, "\(detail), journal")
                                local.enter(isStatic: false)
                                check(local, empty: empty, "\(detail), inherited")
                            }
                        }
                    }
                }

                it("reuses the authority's basic fields and keeps storage resets local to the frame") {
                    let hash = marker.withUnsafeBytes { Keccak256.hash($0) }
                    for fork in HardFork.allCases {
                        let detail = "fork \(fork)"
                        let backend = MockBackend()
                        let state = MemoryState(backend: backend, hardFork: fork)
                        state.resetStorage(address: a)
                        state.deposit(address: a, value: U256(from: 7))
                        _ = state.incNonce(address: a)
                        let basic = BasicAccount(balance: U256(from: 7), nonce: 1)

                        state.setCode(address: a, code: marker, basic: state.basic(address: a))
                        expect(state.accounts[a]?.basic).to(equal(basic), description: detail)
                        expect(state.accounts[a]?.reset).to(beTrue(), description: detail)
                        expect(state.accounts[a]?.codeHash).to(equal(hash), description: detail)

                        state.enter(isStatic: false)
                        state.setCode(address: a, code: [], basic: state.basic(address: a))
                        expect(state.accounts[a]?.basic).to(equal(basic), description: detail)
                        expect(state.accounts[a]?.reset).to(beFalse(), description: detail)
                        expect(state.accounts[a]?.codeHash).to(equal(.KECCAK_EMPTY), description: detail)
                        state.exitRevert()

                        expect(state.accounts[a]?.reset).to(beTrue(), description: detail)
                        expect(state.accounts[a]?.code).to(equal(marker), description: detail)
                        expect(state.accounts[a]?.codeHash).to(equal(hash), description: detail)
                        expect(backend.basicRequests).to(equal([a]), description: detail)
                        expect(backend.codeRequests + backend.codeHashRequests).to(beEmpty(), description: detail)
                    }
                }

                it("returns ordinary and malformed designation bytes without caching") {
                    let codes: [[UInt8]] = [[0x60, 0x01], [], Array(marker.dropLast()), marker + [0], [0xef, 0x01, 0x01] + b.BYTES]
                    for code in codes {
                        let backend = MockBackend()
                        backend.codes[a] = code
                        let state = MemoryState(backend: backend, hardFork: .Berlin)
                        guard case .Code(let bytes) = state.authorityCode(a) else {
                            fail("Expected own code for \(code)")
                            continue
                        }
                        expect(bytes).to(equal(code))
                        expect(backend.codeRequests).to(equal([a]))
                        expect(state.getAuthorityTargetRecursive(authority: a)).to(beNil())
                        expect(state.getAuthorityTarget(authority: a)).to(beNil())
                    }
                }

                it("caches a delegate and reuses it in the same and child substates") {
                    let backend = MockBackend()
                    backend.codes[a] = marker
                    let state = MemoryState(backend: backend, hardFork: .Berlin)
                    for child in [false, false, true] {
                        if child {
                            state.enter(isStatic: false)
                        }
                        guard case .Delegated(let target) = state.authorityCode(a) else {
                            fail("Expected delegated code")
                            continue
                        }
                        expect(target).to(equal(b))
                        expect(backend.codeRequests).to(equal([a]))
                        expect(state.getAuthorityTargetRecursive(authority: a)).to(equal(b))
                    }
                }

                it("resolves the delegate twice with one backend read and no access journal") {
                    let backend = MockBackend()
                    backend.codes[a] = marker
                    let state = MemoryState(backend: backend, hardFork: .Frontier)
                    for _ in 0 ..< 2 {
                        guard case .Delegated(let target) = state.authorityCode(a) else {
                            fail("Expected delegated code")
                            continue
                        }
                        expect(target).to(equal(b))
                        expect(state.metadata.accessedData()).to(beNil())
                    }
                    expect(backend.codeRequests).to(equal([a]))
                }

                it("inherits the cached target through a touch and masks it after a different code write") {
                    let c = H160(from: [UInt8](repeating: 0x33, count: 20))
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Prague)
                    state.setCode(address: a, code: marker)
                    expect(state.getAuthorityTarget(authority: a)).to(equal(b))
                    state.enter(isStatic: false)
                    state.touch(address: a)

                    expect(state.getAuthorityTargetRecursive(authority: a)).to(equal(b))
                    state.setCode(address: a, code: [0xef, 0x01, 0x00] + c.BYTES)
                    expect(state.getAuthorityTargetRecursive(authority: a)).to(beNil())
                    expect(state.parent?.getAuthorityTargetRecursive(authority: a)).to(equal(b))
                    expect(state.getAuthorityTarget(authority: a)).to(equal(c))
                    expect(state.getAuthorityTargetRecursive(authority: a)).to(equal(c))
                    expect(backend.codeRequests).to(beEmpty())
                }

                it("uses code written in the parent when the child inherits a stale delegation target") {
                    let backend = MockBackend()
                    let ownCode: [UInt8] = [0x60, 0x0a]
                    backend.codes[a] = marker
                    let state = MemoryState(backend: backend, hardFork: .Prague)
                    expect(state.getAuthorityTarget(authority: a)).to(equal(b))

                    state.enter(isStatic: false)
                    state.setCode(address: a, code: ownCode)
                    state.enter(isStatic: false)

                    expect(state.getAuthorityTargetRecursive(authority: a)).to(beNil())
                    expect(state.getAuthorityTarget(authority: a)).to(beNil())
                    let executor = Executor(state: state, gasLimit: 0)
                    expect(executor.authorityCode(codeAddress: a)).to(equal(ownCode))
                    expect(state.isCold(b)).to(beTrue())
                }

                it("validates the inherited target against the nearest code across nested writes") {
                    let c = H160(from: [UInt8](repeating: 0x33, count: 20))
                    let backend = MockBackend()
                    backend.codes[a] = marker
                    let state = MemoryState(backend: backend, hardFork: .Prague)
                    expect(state.getAuthorityTarget(authority: a)).to(equal(b))

                    state.enter(isStatic: false)
                    state.setCode(address: a, code: [0xef, 0x01, 0x00] + c.BYTES)
                    state.enter(isStatic: false)
                    state.setCode(address: a, code: marker)
                    expect(state.getAuthorityTargetRecursive(authority: a)).to(equal(b))

                    state.exitRevert()
                    state.exitCommit()
                    expect(state.getAuthorityTargetRecursive(authority: a)).to(beNil())
                    expect(state.getAuthorityTarget(authority: a)).to(equal(c))
                    expect(backend.codeRequests).to(equal([a]))
                }

                it("prefers local code, including empty code, to the backend") {
                    for code: [UInt8] in [[], [0x60, 0x03]] {
                        let backend = MockBackend()
                        backend.codes[a] = marker
                        let state = MemoryState(backend: backend, hardFork: .Berlin)
                        state.setCode(address: a, code: code)
                        guard case .Code(let bytes) = state.authorityCode(a) else {
                            fail("Expected local own code")
                            continue
                        }
                        expect(bytes).to(equal(code))
                        expect(backend.codeRequests).to(beEmpty())
                    }
                }
            }

            context("Read-only backend access") {
                it("does not journal reads of existing or absent accounts, even across committed substates") {
                    let backend = MockBackend()
                    backend.accounts[backend.address1] = BasicAccount(balance: U256(from: 42), nonce: 9)
                    backend.codes[backend.address1] = [0xab]
                    backend.storages[backend.address1] = [backend.storageKey1: H256(from: U256(from: 7).toBigEndian)]

                    for address in [H160.ZERO, backend.address1] {
                        for read in 0 ... 2 {
                            let state = MemoryState(backend: backend, hardFork: .Berlin)
                            state.enter(isStatic: false)
                            for _ in 0 ..< 2 {
                                switch read {
                                case 0:
                                    expect(state.basic(address: address).balance).to(equal(backend.basic(address: address).balance))
                                    expect(state.basic(address: address).nonce).to(equal(backend.basic(address: address).nonce))
                                case 1:
                                    expect(state.code(address: address)).to(equal(backend.code(address: address)))
                                default:
                                    expect(state.storage(address: address, index: backend.storageKey1)).to(equal(backend.storage(address: address, index: backend.storageKey1)))
                                }

                                expect(state.exists(address: address)).to(equal(address == backend.address1))
                                expect(state.accounts.isEmpty).to(beTrue())
                                expect(state.storages.isEmpty).to(beTrue())
                                expect(state.parent?.accounts.isEmpty).to(beTrue())
                                expect(state.parent?.storages.isEmpty).to(beTrue())
                            }

                            state.exitCommit()
                            expect(state.accounts.isEmpty).to(beTrue())
                            expect(state.storages.isEmpty).to(beTrue())
                            expect(state.exists(address: address)).to(equal(address == backend.address1))
                        }
                    }
                }

                it("preserves zero and empty overrides in ancestor and local state") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)
                    state.resetBalance(address: backend.sender)
                    state.setCode(address: backend.sender, code: [])
                    state.setStorage(address: backend.sender, key: backend.storageKey1, value: .ZERO)
                    state.enter(isStatic: false)

                    expect(state.basic(address: backend.sender).balance).to(equal(U256.ZERO))
                    expect(state.code(address: backend.sender)).to(equal([]))
                    expect(state.storage(address: backend.sender, index: backend.storageKey1)).to(equal(H256.ZERO))
                    expect(state.accounts.isEmpty).to(beTrue())
                    expect(state.storages.isEmpty).to(beTrue())

                    state.setCode(address: backend.sender, code: [0xcd])
                    expect(state.code(address: backend.sender)).to(equal([0xcd]))
                    expect(state.originalStorage(address: backend.sender, index: backend.storageKey1)).to(equal(H256(from: U256(from: 555).toBigEndian)))
                }
            }

            context("Original storage after reset") {
                it("preserves a parent reset when a touched child account is committed on every fork") {
                    for fork in HardFork.allCases {
                        let backend = MockBackend()
                        let state = MemoryState(backend: backend, hardFork: fork)
                        state.resetStorage(address: backend.sender)
                        state.enter(isStatic: false)
                        state.touch(address: backend.sender)

                        expect(state.accounts[backend.sender]?.reset).to(beFalse())

                        state.exitCommit()

                        expect(state.accounts[backend.sender]?.reset).to(beTrue(), description: "fork=\(fork)")
                        expect(state.storage(address: backend.sender, index: backend.storageKey1)).to(equal(H256.ZERO))
                        expect(state.originalStorage(address: backend.sender, index: backend.storageKey1)).to(equal(H256.ZERO))
                        expect(state.originalStorage(address: backend.sender, index: .ZERO)).to(equal(H256.ZERO))
                        expect(backend.storage(address: backend.sender, index: backend.storageKey1)).to(equal(H256(from: U256(from: 555).toBigEndian)))
                    }
                }

                it("keeps post-reset parent and child writes through nested commits") {
                    let key1 = H256(from: U256(from: 1).toBigEndian)
                    let key2 = H256(from: U256(from: 2).toBigEndian)
                    let key3 = H256(from: U256(from: 3).toBigEndian)
                    let parentValue = H256(from: U256(from: 11).toBigEndian)
                    let childValue = H256(from: U256(from: 33).toBigEndian)

                    for depth in 1 ... 3 {
                        let backend = MockBackend()
                        let state = MemoryState(backend: backend, hardFork: .Prague)
                        backend.storages[backend.address1] = [key2: H256(from: U256(from: 555).toBigEndian)]
                        state.resetStorage(address: backend.address1)
                        state.setStorage(address: backend.address1, key: key1, value: parentValue)
                        for _ in 0 ..< depth {
                            state.enter(isStatic: false)
                            state.touch(address: backend.address1)
                        }

                        state.setStorage(address: backend.address1, key: key3, value: childValue)
                        state.setCode(address: backend.address1, code: [0xab])
                        expect(state.incNonce(address: backend.address1)).to(beSuccess())

                        for _ in 0 ..< depth {
                            state.exitCommit()

                            expect(state.storage(address: backend.address1, index: key1)).to(equal(parentValue))
                            expect(state.storage(address: backend.address1, index: key2)).to(equal(H256.ZERO))
                            expect(state.storage(address: backend.address1, index: key3)).to(equal(childValue))
                            expect(state.originalStorage(address: backend.address1, index: key2)).to(equal(H256.ZERO))
                            expect(state.code(address: backend.address1)).to(equal([0xab]))
                            expect(state.basic(address: backend.address1).nonce).to(equal(1))
                        }
                        expect(state.accounts[backend.address1]?.reset).to(beTrue())
                    }
                }

                it("clears parent writes only when the child itself resets storage") {
                    let key1 = H256(from: U256(from: 1).toBigEndian)
                    let key2 = H256(from: U256(from: 2).toBigEndian)
                    let parentValue = H256(from: U256(from: 11).toBigEndian)
                    let childValue = H256(from: U256(from: 33).toBigEndian)
                    for parentReset in [false, true] {
                        let backend = MockBackend()
                        let state = MemoryState(backend: backend, hardFork: .Prague)
                        if parentReset {
                            state.resetStorage(address: backend.address1)
                        } else {
                            state.touch(address: backend.address1)
                        }

                        state.setStorage(address: backend.address1, key: key1, value: parentValue)
                        state.setStorage(address: backend.address1, key: key2, value: parentValue)
                        state.enter(isStatic: false)
                        state.resetStorage(address: backend.address1)
                        state.setStorage(address: backend.address1, key: key1, value: childValue)
                        state.exitCommit()

                        expect(state.accounts[backend.address1]?.reset).to(beTrue())
                        expect(state.storage(address: backend.address1, index: key1)).to(equal(childValue))
                        expect(state.storage(address: backend.address1, index: key2)).to(equal(H256.ZERO))
                        expect(state.originalStorage(address: backend.address1, index: key1)).to(equal(H256.ZERO))
                        expect(state.storages[backend.address1]?[key2]).to(beNil())
                    }
                }

                it("does not introduce a reset when neither state resets storage") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Prague)
                    state.touch(address: backend.sender)
                    state.enter(isStatic: false)
                    state.touch(address: backend.sender)
                    state.exitCommit()

                    let original = H256(from: U256(from: 555).toBigEndian)
                    expect(state.accounts[backend.sender]?.reset).to(beFalse())
                    expect(state.storage(address: backend.sender, index: backend.storageKey1)).to(equal(original))
                    expect(state.originalStorage(address: backend.sender, index: backend.storageKey1)).to(equal(original))
                }

                it("restores the outer reset flag and storage when a committed inner reset is reverted") {
                    let parentValue = H256(from: U256(from: 11).toBigEndian)
                    for parentReset in [false, true] {
                        let backend = MockBackend()
                        let state = MemoryState(backend: backend, hardFork: .Prague)
                        if parentReset {
                            state.resetStorage(address: backend.sender)
                        } else {
                            state.touch(address: backend.sender)
                        }

                        state.setStorage(address: backend.sender, key: backend.storageKey1, value: parentValue)
                        state.enter(isStatic: false)
                        state.resetStorage(address: backend.sender)
                        state.enter(isStatic: false)
                        state.touch(address: backend.sender)
                        state.exitCommit()

                        expect(state.originalStorage(address: backend.sender, index: backend.storageKey1)).to(equal(H256.ZERO))
                        state.exitRevert()

                        let original = parentReset ? H256.ZERO : H256(from: U256(from: 555).toBigEndian)
                        expect(state.accounts[backend.sender]?.reset).to(equal(parentReset))
                        expect(state.storage(address: backend.sender, index: backend.storageKey1)).to(equal(parentValue))
                        expect(state.originalStorage(address: backend.sender, index: backend.storageKey1)).to(equal(original))
                    }
                }

                it("uses zero after local and ancestor resets, regardless of subsequent writes") {
                    let backend = MockBackend()
                    backend.storages[backend.address1] = [backend.storageKey1: .MAX]
                    let state = MemoryState(backend: backend, hardFork: .Berlin)
                    let original = H256(from: U256(from: 555).toBigEndian)

                    expect(state.originalStorage(address: backend.sender, index: backend.storageKey1)).to(equal(original))
                    expect(state.originalStorage(address: backend.sender, index: .ZERO)).to(equal(H256.ZERO))

                    state.resetStorage(address: backend.sender)

                    expect(state.originalStorage(address: backend.sender, index: backend.storageKey1)).to(equal(H256.ZERO))
                    expect(state.originalStorage(address: backend.sender, index: .ZERO)).to(equal(H256.ZERO))

                    state.setStorage(address: backend.sender, key: backend.storageKey1, value: original)

                    expect(state.storage(address: backend.sender, index: backend.storageKey1)).to(equal(original))
                    expect(state.originalStorage(address: backend.sender, index: backend.storageKey1)).to(equal(H256.ZERO))

                    state.enter(isStatic: false)
                    state.enter(isStatic: false)
                    state.touch(address: backend.sender)

                    expect(state.accounts[backend.sender]?.reset).to(beFalse())
                    expect(state.originalStorage(address: backend.sender, index: backend.storageKey1)).to(equal(H256.ZERO))
                    expect(state.exists(address: backend.address1)).to(beTrue())
                    expect(state.originalStorage(address: backend.address1, index: backend.storageKey1)).to(equal(H256.MAX))
                    expect(state.originalStorage(address: backend.address1, index: .ZERO)).to(equal(H256.ZERO))
                }

                it("keeps committed resets and removes reverted resets") {
                    for commit in [true, false] {
                        let backend = MockBackend()
                        let state = MemoryState(backend: backend, hardFork: .Berlin)
                        state.enter(isStatic: false)
                        state.resetStorage(address: backend.sender)

                        expect(state.originalStorage(address: backend.sender, index: backend.storageKey1)).to(equal(H256.ZERO))
                        if commit {
                            state.exitCommit()
                        } else {
                            state.exitRevert()
                        }

                        let expected = commit ? H256.ZERO : H256(from: U256(from: 555).toBigEndian)
                        expect(state.originalStorage(address: backend.sender, index: backend.storageKey1)).to(equal(expected))
                    }
                }
            }

            context("Account lookups and Caching") {
                it("should fetch account from backend and cache it locally for balance and nonce") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)

                    let acc = state.getAccountAndTouch(backend.address1)
                    expect(acc.basic.balance).to(equal(U256.ZERO))
                    expect(backend.basicRequests).to(equal([backend.address1]))

                    state.accounts[backend.address1]?.basic = BasicAccount(balance: U256(from: 2000), nonce: 5)

                    expect(state.basic(address: backend.address1).balance).to(equal(U256(from: 2000)))
                    expect(state.basic(address: backend.address1).nonce).to(equal(UInt64(5)))
                    expect(backend.basicRequests).to(equal([backend.address1]))
                    expect(backend.accounts[backend.address1]).to(beNil())
                }

                it("finds an account in a parent state") {
                    let backend = MockBackend()
                    let parentState = MemoryState(backend: backend, hardFork: .Berlin)
                    parentState.accounts[backend.address1] = StateAccount(basic: BasicAccount(balance: U256(from: 500), nonce: 10), code: [10, 20], reset: true)

                    let childState = MemoryState(metadata: parentState.metadata.spitChild(isStatic: false), backend: backend)
                    childState.parent = parentState

                    let knownAcc = childState.knownAccount(backend.address1)
                    expect(knownAcc).toNot(beNil())
                    expect(knownAcc?.basic.balance).to(equal(U256(from: 500)))
                    expect(knownAcc?.basic.nonce).to(equal(UInt64(10)))
                    expect(knownAcc?.code).to(equal([10, 20]))
                    expect(knownAcc?.reset).to(equal(true))

                    expect(childState.knownAccount(backend.address1)?.basic.balance).to(equal(U256(from: 500)))
                    expect(childState.knownAccount(backend.address1)?.basic.nonce).to(equal(UInt64(10)))
                }
            }

            context("Account state Balance and Nonce Mutations") {
                it("Deposit and withdraw for current state") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)

                    let acc = state.getAccountAndTouch(backend.sender)
                    expect(acc.basic.balance).to(equal(U256(from: 3003)))

                    state.deposit(address: backend.sender, value: U256(from: 1000))
                    expect(state.basic(address: backend.sender).balance).to(equal(U256(from: 4003)))
                    expect(backend.basic(address: backend.sender).balance).to(equal(U256(from: 3003)))
                    expect(state.basic(address: backend.sender).nonce).to(equal(UInt64(10)))
                    expect(backend.basic(address: backend.sender).nonce).to(equal(UInt64(10)))

                    let res = state.withdraw(address: backend.sender, value: U256(from: 2003))
                    expect(res).to(beSuccess())

                    expect(state.basic(address: backend.sender).balance).to(equal(U256(from: 2000)))
                    expect(backend.basic(address: backend.sender).balance).to(equal(U256(from: 3003)))
                    expect(state.basic(address: backend.sender).nonce).to(equal(UInt64(10)))
                    expect(backend.basic(address: backend.sender).nonce).to(equal(UInt64(10)))
                }

                it("Deposit and withdraw for substate") {
                    let backend = MockBackend()
                    let parentState = MemoryState(backend: backend, hardFork: .Berlin)
                    let childState = MemoryState(metadata: parentState.metadata.spitChild(isStatic: false), backend: backend)
                    childState.parent = parentState

                    parentState.deposit(address: backend.sender, value: U256(from: 1000))
                    expect(parentState.basic(address: backend.sender).balance).to(equal(U256(from: 4003)))
                    expect(childState.basic(address: backend.sender).balance).to(equal(U256(from: 4003)))
                    expect(backend.basic(address: backend.sender).balance).to(equal(U256(from: 3003)))
                    expect(childState.basic(address: backend.sender).nonce).to(equal(UInt64(10)))
                    expect(backend.basic(address: backend.sender).nonce).to(equal(UInt64(10)))

                    childState.deposit(address: backend.sender, value: U256(from: 1700))
                    expect(parentState.basic(address: backend.sender).balance).to(equal(U256(from: 4003)))
                    expect(childState.basic(address: backend.sender).balance).to(equal(U256(from: 5703)))
                    expect(backend.basic(address: backend.sender).balance).to(equal(U256(from: 3003)))
                    expect(childState.basic(address: backend.sender).nonce).to(equal(UInt64(10)))
                    expect(backend.basic(address: backend.sender).nonce).to(equal(UInt64(10)))

                    let res1 = parentState.withdraw(address: backend.sender, value: U256(from: 2003))
                    expect(res1).to(beSuccess())
                    expect(parentState.basic(address: backend.sender).balance).to(equal(U256(from: 2000)))
                    expect(childState.basic(address: backend.sender).balance).to(equal(U256(from: 5703)))
                    expect(backend.basic(address: backend.sender).balance).to(equal(U256(from: 3003)))
                    expect(childState.basic(address: backend.sender).nonce).to(equal(UInt64(10)))
                    expect(backend.basic(address: backend.sender).nonce).to(equal(UInt64(10)))

                    let res2 = childState.withdraw(address: backend.sender, value: U256(from: 1323))
                    expect(res2).to(beSuccess())
                    expect(parentState.basic(address: backend.sender).balance).to(equal(U256(from: 2000)))
                    expect(childState.basic(address: backend.sender).balance).to(equal(U256(from: 4380)))
                    expect(backend.basic(address: backend.sender).balance).to(equal(U256(from: 3003)))
                    expect(childState.basic(address: backend.sender).nonce).to(equal(UInt64(10)))
                    expect(backend.basic(address: backend.sender).nonce).to(equal(UInt64(10)))
                }

                it("Deposit and Reset balance for current state") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)

                    let acc = state.getAccountAndTouch(backend.sender)
                    expect(acc.basic.balance).to(equal(U256(from: 3003)))

                    state.deposit(address: backend.sender, value: U256(from: 1000))
                    expect(state.basic(address: backend.sender).balance).to(equal(U256(from: 4003)))
                    expect(backend.basic(address: backend.sender).balance).to(equal(U256(from: 3003)))

                    state.resetBalance(address: backend.sender)
                    expect(state.basic(address: backend.sender).balance).to(equal(U256.ZERO))
                    expect(backend.basic(address: backend.sender).balance).to(equal(U256(from: 3003)))
                }

                it("Deposit and Reset balance for substate") {
                    let backend = MockBackend()
                    let parentState = MemoryState(backend: backend, hardFork: .Berlin)
                    let childState = MemoryState(metadata: parentState.metadata.spitChild(isStatic: false), backend: backend)
                    childState.parent = parentState

                    parentState.deposit(address: backend.sender, value: U256(from: 1000))
                    expect(parentState.basic(address: backend.sender).balance).to(equal(U256(from: 4003)))
                    expect(childState.basic(address: backend.sender).balance).to(equal(U256(from: 4003)))
                    expect(backend.basic(address: backend.sender).balance).to(equal(U256(from: 3003)))

                    childState.deposit(address: backend.sender, value: U256(from: 1700))
                    expect(parentState.basic(address: backend.sender).balance).to(equal(U256(from: 4003)))
                    expect(childState.basic(address: backend.sender).balance).to(equal(U256(from: 5703)))
                    expect(backend.basic(address: backend.sender).balance).to(equal(U256(from: 3003)))

                    parentState.resetBalance(address: backend.sender)
                    expect(parentState.basic(address: backend.sender).balance).to(equal(U256.ZERO))
                    expect(childState.basic(address: backend.sender).balance).to(equal(U256(from: 5703)))
                    expect(backend.basic(address: backend.sender).balance).to(equal(U256(from: 3003)))

                    childState.resetBalance(address: backend.sender)
                    expect(parentState.basic(address: backend.sender).balance).to(equal(U256.ZERO))
                    expect(childState.basic(address: backend.sender).balance).to(equal(U256.ZERO))
                    expect(backend.basic(address: backend.sender).balance).to(equal(U256(from: 3003)))
                }

                it("withdraws the entire balance") {
                    for fork in HardFork.allCases {
                        let backend = MockBackend()
                        let state = MemoryState(backend: backend, hardFork: fork)

                        let result = state.withdraw(address: backend.sender, value: U256(from: 3003))
                        expect(result).to(beSuccess(), description: "\(fork)")
                        expect(state.basic(address: backend.sender).balance).to(equal(.ZERO), description: "\(fork)")
                    }
                }

                it("withdraw with OutOfFunds") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)

                    let acc = state.getAccountAndTouch(backend.sender)
                    expect(acc.basic.balance).to(equal(U256(from: 3003)))

                    let res = state.withdraw(address: backend.sender, value: U256(from: 3004))
                    expect(res).to(beFailure { error in expect(error).to(equal(.OutOfFund)) })

                    expect(state.basic(address: backend.sender).balance).to(equal(U256(from: 3003)))
                    expect(backend.basic(address: backend.sender).balance).to(equal(U256(from: 3003)))
                    expect(state.basic(address: backend.sender).nonce).to(equal(UInt64(10)))
                    expect(backend.basic(address: backend.sender).nonce).to(equal(UInt64(10)))
                }

                it("Increment nonce for current state") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)

                    let acc = state.getAccountAndTouch(backend.sender)
                    expect(acc.basic.nonce).to(equal(UInt64(10)))

                    let res = state.incNonce(address: backend.sender)
                    expect(res).to(beSuccess())

                    expect(state.basic(address: backend.sender).balance).to(equal(U256(from: 3003)))
                    expect(backend.basic(address: backend.sender).balance).to(equal(U256(from: 3003)))
                    expect(state.basic(address: backend.sender).nonce).to(equal(UInt64(11)))
                    expect(backend.basic(address: backend.sender).nonce).to(equal(UInt64(10)))
                }

                it("Increment nonce for substate") {
                    let backend = MockBackend()
                    let parentState = MemoryState(backend: backend, hardFork: .Berlin)
                    let childState = MemoryState(metadata: parentState.metadata.spitChild(isStatic: false), backend: backend)
                    childState.parent = parentState

                    let res1 = parentState.incNonce(address: backend.sender)
                    expect(res1).to(beSuccess())
                    expect(parentState.basic(address: backend.sender).nonce).to(equal(UInt64(11)))
                    expect(childState.basic(address: backend.sender).nonce).to(equal(UInt64(11)))
                    expect(backend.basic(address: backend.sender).nonce).to(equal(UInt64(10)))

                    let res2 = childState.incNonce(address: backend.sender)
                    expect(res2).to(beSuccess())
                    expect(parentState.basic(address: backend.sender).nonce).to(equal(UInt64(11)))
                    expect(childState.basic(address: backend.sender).nonce).to(equal(UInt64(12)))
                    expect(backend.basic(address: backend.sender).nonce).to(equal(UInt64(10)))
                }

                it("increments nonce to its maximum and rejects the next increment") {
                    for fork in HardFork.allCases {
                        let backend = MockBackend()
                        let account = BasicAccount(balance: U256(from: 3003), nonce: UInt64.max - 1)
                        backend.accounts[backend.address1] = account
                        let state = MemoryState(backend: backend, hardFork: fork)

                        let last = state.incNonce(address: backend.address1)
                        expect(last).to(beSuccess(), description: "\(fork)")
                        expect(state.basic(address: backend.address1).nonce).to(equal(UInt64.max), description: "\(fork)")

                        let overflow = state.incNonce(address: backend.address1)
                        expect(overflow).to(beFailure { error in expect(error).to(equal(.MaxNonce)) }, description: "\(fork)")
                        expect(state.basic(address: backend.address1).nonce).to(equal(UInt64.max), description: "\(fork)")
                        expect(state.basic(address: backend.address1).balance).to(equal(account.balance), description: "\(fork)")
                        expect(backend.basic(address: backend.address1)).to(equal(account), description: "\(fork)")
                    }
                }

                it("Account code for current state") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)

                    expect(state.code(address: backend.sender)).to(equal([10, 20, 30]))
                    expect(backend.code(address: backend.sender)).to(equal([10, 20, 30]))

                    expect(state.knownAccount(backend.address1)?.code).to(beNil())
                    expect(state.code(address: backend.address1)).to(equal([]))
                    expect(state.knownAccount(backend.address1)).to(beNil())
                    expect(backend.code(address: backend.address1)).to(equal([]))

                    state.setCode(address: backend.sender, code: [8, 5, 3])
                    state.setCode(address: backend.address1, code: [3, 5, 8])

                    expect(state.code(address: backend.sender)).to(equal([8, 5, 3]))
                    expect(backend.code(address: backend.sender)).to(equal([10, 20, 30]))
                    expect(state.code(address: backend.address1)).to(equal([3, 5, 8]))
                    expect(backend.code(address: backend.address1)).to(equal([]))
                }
            }

            context("Account reads and touches") {
                it("reads account data without touching the parent or child") {
                    let backend = MockBackend()
                    let parentState = MemoryState(backend: backend, hardFork: .Berlin)
                    let childState = MemoryState(metadata: parentState.metadata.spitChild(isStatic: false), backend: backend)
                    childState.parent = parentState

                    expect(parentState.knownAccount(backend.sender)).to(beNil())
                    expect(childState.knownAccount(backend.sender)).to(beNil())

                    expect(parentState.basic(address: backend.sender).balance).to(equal(U256(from: 3003)))
                    expect(parentState.knownAccount(backend.sender)).to(beNil())
                    expect(childState.knownAccount(backend.sender)).to(beNil())
                    expect(childState.basic(address: backend.sender).balance).to(equal(U256(from: 3003)))

                    expect(parentState.knownAccount(backend.address1)).to(beNil())
                    expect(childState.knownAccount(backend.address1)).to(beNil())

                    expect(childState.basic(address: backend.address1).balance).to(equal(U256.ZERO))
                    expect(parentState.knownAccount(backend.address1)).to(beNil())
                    expect(childState.knownAccount(backend.address1)).to(beNil())
                }

                it("inherits parent touches and keeps child touches local") {
                    let backend = MockBackend()
                    let parentState = MemoryState(backend: backend, hardFork: .Berlin)
                    let childState = MemoryState(metadata: parentState.metadata.spitChild(isStatic: false), backend: backend)
                    childState.parent = parentState

                    expect(parentState.knownAccount(backend.sender)).to(beNil())
                    expect(childState.knownAccount(backend.sender)).to(beNil())

                    parentState.touch(address: backend.sender)
                    expect(parentState.knownAccount(backend.sender)?.basic.balance).to(equal(U256(from: 3003)))
                    expect(childState.knownAccount(backend.sender)?.basic.balance).to(equal(U256(from: 3003)))

                    expect(parentState.knownAccount(backend.address1)).to(beNil())
                    expect(childState.knownAccount(backend.address1)).to(beNil())

                    childState.touch(address: backend.address1)
                    expect(parentState.knownAccount(backend.address1)).to(beNil())
                    expect(childState.knownAccount(backend.address1)?.basic.balance).to(equal(U256.ZERO))
                }
            }

            context("Storage Management") {
                let key1 = H256(from: U256(from: 10).toBigEndian)
                let val1 = H256(from: [UInt8](repeating: 0xff, count: 32))
                let expectedVal = H256(from: U256(from: 555).toBigEndian)

                it("should handle storage and resets for current state") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)

                    expect(state.knownStorage(address: backend.sender, key: backend.storageKey1)).to(beNil())
                    expect(state.knownStorage(address: backend.address1, key: key1)).to(beNil())

                    expect(state.storage(address: backend.sender, index: backend.storageKey1)).to(equal(expectedVal))
                    expect(state.knownStorage(address: backend.sender, key: backend.storageKey1)).to(beNil())

                    // Set value and then reset
                    state.setStorage(address: backend.address1, key: key1, value: val1)
                    expect(state.knownStorage(address: backend.address1, key: key1)).to(equal(val1))
                    // Account was not cashed before at all
                    expect(state.knownAccount(backend.address1)?.reset).to(beNil())

                    // Account cashed
                    state.resetStorage(address: backend.address1)

                    expect(state.storages[backend.address1]).to(beNil())
                    expect(state.storage(address: backend.sender, index: backend.storageKey1)).to(equal(expectedVal))
                    expect(state.accounts[backend.address1]?.reset).to(beTrue())
                    // Reset account should return zero valued
                    expect(state.knownStorage(address: backend.address1, key: key1)).to(equal(H256.ZERO))
                }

                it("should handle storage and resets for substate") {
                    let backend = MockBackend()
                    let parentState = MemoryState(backend: backend, hardFork: .Berlin)
                    let childState = MemoryState(metadata: parentState.metadata.spitChild(isStatic: false), backend: backend)
                    childState.parent = parentState

                    expect(parentState.knownStorage(address: backend.sender, key: backend.storageKey1)).to(beNil())
                    expect(childState.knownStorage(address: backend.sender, key: backend.storageKey1)).to(beNil())

                    expect(parentState.storage(address: backend.sender, index: backend.storageKey1)).to(equal(expectedVal))
                    expect(parentState.knownStorage(address: backend.sender, key: backend.storageKey1)).to(beNil())
                    expect(childState.knownStorage(address: backend.sender, key: backend.storageKey1)).to(beNil())

                    // Set value and then reset
                    parentState.setStorage(address: backend.sender, key: key1, value: val1)
                    expect(parentState.knownStorage(address: backend.sender, key: key1)).to(equal(val1))
                    expect(childState.knownStorage(address: backend.sender, key: key1)).to(equal(val1))
                    expect(parentState.knownAccount(backend.sender)?.reset).to(beNil())
                    expect(childState.knownAccount(backend.sender)?.reset).to(beNil())

                    let val2 = H256(from: [UInt8](repeating: 0xee, count: 32))

                    childState.setStorage(address: backend.sender, key: backend.storageKey1, value: val2)
                    expect(parentState.knownStorage(address: backend.sender, key: key1)).to(equal(val1))
                    expect(childState.knownStorage(address: backend.sender, key: backend.storageKey1)).to(equal(val2))
                    expect(parentState.knownAccount(backend.sender)?.reset).to(beNil())
                    expect(childState.knownAccount(backend.sender)?.reset).to(beNil())

                    // Account cashed
                    parentState.resetStorage(address: backend.sender)

                    expect(parentState.storages[backend.sender]).to(beNil())
                    expect(parentState.accounts[backend.sender]?.reset).to(beTrue())
                    expect(parentState.knownStorage(address: backend.sender, key: key1)).to(equal(H256.ZERO))

                    expect(childState.knownStorage(address: backend.sender, key: backend.storageKey1)).to(equal(val2))
                    expect(childState.accounts[backend.sender]?.reset).to(beNil())

                    childState.resetStorage(address: backend.sender)

                    expect(parentState.storages[backend.sender]).to(beNil())
                    expect(parentState.accounts[backend.sender]?.reset).to(beTrue())
                    expect(childState.storages[backend.sender]).to(beNil())
                    expect(childState.accounts[backend.sender]?.reset).to(beTrue())

                    expect(parentState.knownStorage(address: backend.sender, key: key1)).to(equal(H256.ZERO))
                    expect(childState.knownStorage(address: backend.sender, key: backend.storageKey1)).to(equal(H256.ZERO))
                }
            }

            context("Track create and deleted accounts state") {
                it("setDeleted, isDeleted") {
                    let backend = MockBackend()
                    let parent = MemoryState(backend: backend, hardFork: .Berlin)
                    let child = MemoryState(metadata: parent.metadata.spitChild(isStatic: false), backend: backend)
                    child.parent = parent

                    // Case 1: Inherited from parent
                    let addr1 = H160(from: [UInt8](repeating: 0x01, count: 20))
                    expect(parent.isDeleted(addr1)).to(beFalse())
                    expect(child.isDeleted(addr1)).to(beFalse())

                    parent.setDeleted(address: addr1)
                    expect(parent.isDeleted(addr1)).to(beTrue())
                    expect(child.isDeleted(addr1)).to(beTrue())

                    // Case 2: Set in child
                    let addr2 = H160(from: [UInt8](repeating: 0x02, count: 20))
                    child.setDeleted(address: addr2)
                    expect(parent.isDeleted(addr2)).to(beFalse())
                    expect(child.isDeleted(addr2)).to(beTrue())

                    // Case 3: Not deleted
                    let addr3 = H160(from: [UInt8](repeating: 0x03, count: 20))
                    expect(parent.isDeleted(addr3)).to(beFalse())
                    expect(child.isDeleted(addr3)).to(beFalse())
                }

                it("setCreated, isCreated") {
                    let backend = MockBackend()
                    let parent = MemoryState(backend: backend, hardFork: .Berlin)
                    let child = MemoryState(metadata: parent.metadata.spitChild(isStatic: false), backend: backend)
                    child.parent = parent

                    // Case 1: Inherited from parent
                    let addr1 = H160(from: [UInt8](repeating: 0x01, count: 20))
                    expect(parent.isCreated(addr1)).to(beFalse())
                    expect(child.isCreated(addr1)).to(beFalse())

                    parent.setCreated(address: addr1)
                    expect(parent.isCreated(addr1)).to(beTrue())
                    expect(child.isCreated(addr1)).to(beTrue())

                    // Case 2: Set in child
                    let addr2 = H160(from: [UInt8](repeating: 0x02, count: 20))
                    child.setCreated(address: addr2)
                    expect(parent.isCreated(addr2)).to(beFalse())
                    expect(child.isCreated(addr2)).to(beTrue())

                    // Case 3: Not created
                    let addr3 = H160(from: [UInt8](repeating: 0x03, count: 20))
                    expect(parent.isCreated(addr3)).to(beFalse())
                    expect(child.isCreated(addr3)).to(beFalse())
                }
            }

            context("Environmental Data") {
                it("gasPrice") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)
                    expect(state.gasPrice()).to(equal(U256(from: 333)))
                }

                it("origin") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)
                    expect(state.origin()).to(equal(backend.sender))
                }

                it("blockHash") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)
                    expect(state.blockHash(number: U256.ZERO)).to(equal(H256(from: U256(from: 100).toBigEndian)))
                    expect(state.blockHash(number: U256(from: 1))).to(beNil())
                }

                it("blockNumber") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)
                    expect(state.blockNumber()).to(equal(U256(from: 1000)))
                }

                it("blockCoinbase") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)
                    expect(state.blockCoinbase()).to(equal(backend.coinBase))
                }

                it("blockTimestamp") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)
                    expect(state.blockTimestamp()).to(equal(U256(from: 1234567890)))
                }

                it("blockDifficulty") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)
                    expect(state.blockDifficulty()).to(equal(U256(from: 999)))
                }

                it("blockRandomness") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)
                    expect(state.blockRandomness()).to(equal(H256(from: U256(from: 22).toBigEndian)))
                }

                it("blockGasLimit") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)
                    expect(state.blockGasLimit()).to(equal(U256(from: 8000000)))
                }

                it("blockBaseFeePerGas") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)
                    expect(state.blockBaseFeePerGas()).to(equal(U256(from: 300)))
                }

                it("chainId") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)
                    expect(state.chainId()).to(equal(U256(from: 1)))
                }

                it("blobGasPrice") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)
                    expect(state.blobGasPrice()).to(equal(U128(from: 410)))
                }

                it("getBlobHash") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)
                    expect(state.getBlobHash(index: 0)).to(equal(U256(from: 601)))
                }

                it("finds the backend sender and creates a local account when an absent address is touched") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)
                    expect(state.exists(address: backend.sender)).to(beTrue())
                    expect(state.exists(address: backend.address1)).to(beFalse())

                    state.touch(address: backend.address1)
                    expect(state.exists(address: backend.address1)).to(beTrue())
                    expect(backend.existsRequests).to(equal([backend.sender, backend.address1]))
                }

                it("isEmptyStorage") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)
                    expect(state.isEmptyStorage(address: backend.address1)).to(beTrue())
                    expect(state.isEmptyStorage(address: backend.sender)).to(beFalse())
                }

                it("originalStorage") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)
                    expect(state.originalStorage(address: backend.sender, index: backend.storageKey1)).to(equal(H256(from: U256(from: 555).toBigEndian)))
                    expect(state.originalStorage(address: backend.address1, index: backend.storageKey1)).to(equal(H256.ZERO))
                }
            }

            context("Handle transfers") {
                it("Transfer with OutOfFund and self transfer") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)

                    expect(state.basic(address: backend.sender).balance).to(equal(U256(from: 3003)))
                    expect(state.basic(address: backend.address1).balance).to(equal(U256.ZERO))

                    let transfer1 = Transfer(source: backend.address1, target: backend.sender, value: U256(from: 50))
                    let res1 = state.transfer(transfer: transfer1)
                    expect(res1).to(beFailure { error in expect(error).to(equal(.OutOfFund)) })
                    expect(state.basic(address: backend.sender).balance).to(equal(U256(from: 3003)))
                    expect(state.basic(address: backend.address1).balance).to(equal(U256.ZERO))

                    let transfer2 = Transfer(source: backend.sender, target: backend.sender, value: U256(from: 50))
                    let res2 = state.transfer(transfer: transfer2)
                    expect(res2).to(beSuccess())
                    expect(state.basic(address: backend.sender).balance).to(equal(U256(from: 3003)))
                }

                it("transfers the entire balance to a funded recipient") {
                    for fork in HardFork.allCases {
                        let backend = MockBackend()
                        backend.accounts[backend.address1] = BasicAccount(balance: U256(from: 17), nonce: 0)
                        let state = MemoryState(backend: backend, hardFork: fork)
                        let transfer = Transfer(source: backend.sender, target: backend.address1, value: U256(from: 3003))

                        let result = state.transfer(transfer: transfer)
                        expect(result).to(beSuccess(), description: "\(fork)")
                        expect(state.basic(address: backend.sender).balance).to(equal(.ZERO), description: "\(fork)")
                        expect(state.basic(address: backend.address1).balance).to(equal(U256(from: 3020)), description: "\(fork)")
                    }
                }

                it("Successful transfer") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)

                    expect(state.basic(address: backend.sender).balance).to(equal(U256(from: 3003)))
                    expect(state.basic(address: backend.address1).balance).to(equal(U256.ZERO))

                    let transfer1 = Transfer(source: backend.sender, target: backend.address1, value: U256(from: 50))
                    let res = state.transfer(transfer: transfer1)
                    expect(res).to(beSuccess())
                    expect(state.basic(address: backend.sender).balance).to(equal(U256(from: 2953)))
                    expect(state.basic(address: backend.address1).balance).to(equal(U256(from: 50)))
                }
            }

            context("code hashes") {
                let address = H160(from: [UInt8](repeating: 0x01, count: 20))
                // Rust sha3::Keccak256 reference vectors for "abc" and STOP.
                let abc = try! H256.fromString(hex: "4e03657aea45a94fc7d47ba826c8d667c0d1e6e33a64a036ec44f58fa12d6c45").get()
                let stop = try! H256.fromString(hex: "bc36789e7a1e281436464229828f817d6612f7b477d66591ff96a9e064bcc98a").get()

                it("loads each backend field on demand and caches empty results per address") {
                    for fork in HardFork.allCases {
                        let backend = MockBackend()
                        let absent = H160.ZERO
                        backend.codes[address] = [0x00]
                        backend.codeHashes[address] = stop

                        let state = MemoryState(backend: backend, hardFork: fork)
                        expect(state.codeHash(address: address)).to(equal(stop))
                        expect(state.code(address: absent)).to(equal([]))
                        expect(backend.codeRequests).to(equal([absent]))
                        expect(backend.codeHashRequests).to(equal([address]))

                        for _ in 0 ..< 2 {
                            expect(state.code(address: address)).to(equal([0x00]))
                            expect(state.codeHash(address: address)).to(equal(stop))
                            expect(state.codeHash(address: absent)).to(equal(.KECCAK_EMPTY))
                            expect(state.code(address: absent)).to(equal([]))
                        }

                        expect(backend.codeRequests).to(equal([absent, address]))
                        expect(backend.codeHashRequests).to(equal([address, absent]))
                        expect(backend.basicRequests).to(beEmpty())
                        expect(backend.hasCodeRequests).to(beEmpty())
                        expect(state.accounts).to(beEmpty())
                        expect(state.exists(address: absent)).to(beFalse())
                        expect(state.isCold(address)).to(beTrue())
                        expect(state.isCold(absent)).to(beTrue())
                    }
                }

                it("shares backend reads across frames while code overrides follow the journal") {
                    for commit in [true, false] {
                        let backend = MockBackend()
                        backend.codes[address] = [0x00]
                        backend.codeHashes[address] = stop
                        let state = MemoryState(backend: backend, hardFork: .Berlin)
                        state.enter(isStatic: false)
                        expect(state.code(address: address)).to(equal([0x00]))
                        expect(state.parent?.codeHash(address: address)).to(equal(stop))

                        state.enter(isStatic: false)
                        expect(state.parent?.code(address: address)).to(equal([0x00]))
                        expect(state.codeHash(address: address)).to(equal(stop))

                        state.metadata.accessAddress(address)
                        state.setCode(address: address, code: [])
                        expect(state.hasCode(address: address)).to(beFalse())
                        expect(state.isEmpty(address: address)).to(beTrue())
                        expect(state.code(address: address)).to(equal([]))
                        expect(state.codeHash(address: address)).to(equal(.KECCAK_EMPTY))
                        expect(state.parent?.code(address: address)).to(equal([0x00]))
                        expect(state.parent?.codeHash(address: address)).to(equal(stop))

                        if commit {
                            state.exitCommit()
                        } else {
                            state.exitRevert()
                        }

                        expect(state.code(address: address)).to(equal(commit ? [] : [0x00]))
                        expect(state.codeHash(address: address)).to(equal(commit ? .KECCAK_EMPTY : stop))
                        expect(state.hasCode(address: address)).to(equal(!commit))
                        expect(state.isEmpty(address: address)).to(equal(commit))
                        expect(backend.hasCodeRequests).to(beEmpty())
                        expect(state.isCold(address)).to(equal(!commit))

                        state.exitRevert()
                        state.enter(isStatic: true)
                        expect(state.code(address: address)).to(equal([0x00]))
                        expect(state.codeHash(address: address)).to(equal(stop))
                        expect(state.isCold(address)).to(beTrue())
                        expect(backend.codeRequests).to(equal([address]))
                        expect(backend.codeHashRequests).to(equal([address]))

                        state.exitRevert()
                    }
                }

                it("reads a fresh backend snapshot for each root state") {
                    let backend = MockBackend()
                    do {
                        let state = MemoryState(backend: backend, hardFork: .Frontier)
                        expect(state.code(address: address)).to(equal([]))
                        expect(state.codeHash(address: address)).to(equal(.KECCAK_EMPTY))
                    }

                    backend.codes[address] = [0x00]
                    backend.codeHashes[address] = stop

                    let metadata = MemoryState.Metadata(hardFork: .Frontier)
                    let next = MemoryState(metadata: metadata, backend: backend)
                    expect(next.code(address: address)).to(equal([0x00]))
                    expect(next.codeHash(address: address)).to(equal(stop))
                    expect(backend.codeRequests).to(equal([address, address]))
                    expect(backend.codeHashRequests).to(equal([address, address]))
                }

                it("serves a contract's backend hash without loading code or journaling reads") {
                    let backend = MockBackend()
                    backend.accounts[address] = BasicAccount(balance: .ZERO, nonce: 1)
                    backend.codeHashes[address] = abc
                    backend.codes[address] = [0xfe]

                    let state = MemoryState(backend: backend, hardFork: .Prague)
                    state.enter(isStatic: true)
                    expect(state.codeHash(address: address)).to(equal(abc))
                    expect(backend.basicRequests).to(beEmpty())
                    expect(state.isEmpty(address: address)).to(beFalse())
                    expect(backend.basicRequests).to(beEmpty())
                    expect(backend.codeHashRequests).to(equal([address]))
                    expect(backend.hasCodeRequests).to(beEmpty())
                    expect(backend.codeRequests).to(beEmpty())
                    expect(state.accounts).to(beEmpty())
                    expect(state.parent?.accounts).to(beEmpty())

                    state.exitCommit()
                    expect(state.accounts).to(beEmpty())
                }

                it("decides emptiness from balance and nonce before asking the backend whether it has code") {
                    for known in [false, true] {
                        for (balance, nonce, empty) in [
                            (UInt64(0), UInt64(0), true), (1, 0, false), (0, 1, false), (UInt64.max, UInt64.max, false),
                        ] {
                            let backend = MockBackend()
                            backend.codeHashes[address] = .KECCAK_EMPTY
                            backend.storages[address] = [.ZERO: .MAX]

                            let state = MemoryState(backend: backend, hardFork: .Prague)
                            let basic = BasicAccount(balance: U256(from: balance), nonce: nonce)

                            if known {
                                state.accounts[address] = StateAccount(basic: basic, code: nil, reset: false)
                            } else {
                                backend.accounts[address] = basic
                            }

                            let detail = "known \(known), balance \(balance), nonce \(nonce)"
                            expect(state.isEmpty(address: address)).to(equal(empty), description: detail)
                            expect(backend.basicRequests).to(equal(known ? [] : [address]), description: detail)
                            expect(backend.hasCodeRequests).to(equal(empty ? [address] : []), description: detail)
                            expect(backend.codeHashRequests).to(beEmpty(), description: detail)
                            expect(backend.codeRequests).to(beEmpty(), description: detail)
                            expect(state.codeHash(address: address)).to(equal(.KECCAK_EMPTY), description: detail)
                        }
                    }
                }

                it("decides from code set in this transaction without asking the backend whether it has code") {
                    for (code, empty) in [([UInt8](), true), ([0x00], false)] {
                        let backend = MockBackend()
                        // The backend disagrees on purpose: only the code set locally may decide.
                        backend.codes[address] = code.isEmpty ? [0x00] : []

                        let state = MemoryState(backend: backend, hardFork: .Prague)
                        state.setCode(address: address, code: code)
                        let detail = "code \(code)"

                        expect(state.isEmpty(address: address)).to(equal(empty), description: detail)
                        expect(backend.basicRequests).to(equal([address]), description: detail)
                        expect(backend.hasCodeRequests).to(beEmpty(), description: detail)
                        expect(backend.codeHashRequests).to(beEmpty(), description: detail)
                        expect(backend.codeRequests).to(beEmpty(), description: detail)
                    }
                }

                it("uses previously read bytecode or its hash to decide code presence and emptiness") {
                    for (readHash, touched) in [(false, false), (false, true), (true, false), (true, true)] {
                        for (code, basic, hasCode, empty) in [
                            ([UInt8(0x00)], BasicAccount.default, true, false),
                            ([], .default, false, true),
                            ([], BasicAccount(balance: U256(from: 1), nonce: 0), false, false),
                            ([], BasicAccount(balance: .ZERO, nonce: 1), false, false),
                        ] {
                            let backend = MockBackend()
                            backend.accounts[address] = basic
                            backend.codes[address] = code
                            backend.codeHashes[address] = hasCode ? stop : .KECCAK_EMPTY
                            let state = MemoryState(backend: backend, hardFork: .Prague)

                            if readHash {
                                _ = state.codeHash(address: address)
                            } else {
                                _ = state.code(address: address)
                            }

                            if touched {
                                state.touch(address: address)
                                expect(backend.basicRequests).to(equal([address]))
                            }

                            expect(state.hasCode(address: address)).to(equal(hasCode))
                            expect(state.isEmpty(address: address)).to(equal(empty))
                            expect(backend.hasCodeRequests).to(beEmpty())
                            expect(backend.basicRequests).to(equal(touched || !hasCode ? [address] : []))
                            expect(backend.codeRequests).to(equal(readHash ? [] : [address]))
                            expect(backend.codeHashRequests).to(equal(readHash ? [address] : []))
                        }
                    }
                }

                it("reports local code and falls back to the backend on a cache miss") {
                    let backend = MockBackend()
                    backend.codes[address] = [0x00]

                    let state = MemoryState(backend: backend, hardFork: .Prague)
                    expect(state.exists(address: address)).to(beTrue())
                    expect(state.hasCode(address: address)).to(beTrue())

                    state.touch(address: address)
                    expect(state.hasCode(address: address)).to(beTrue())
                    expect(backend.hasCodeRequests).to(equal([address, address]))

                    state.setCode(address: address, code: [])
                    expect(state.hasCode(address: address)).to(beFalse())

                    state.setCode(address: address, code: [0x61, 0x62, 0x63])
                    expect(state.hasCode(address: address)).to(beTrue())

                    state.enter(isStatic: false)
                    expect(state.hasCode(address: address)).to(beTrue())

                    state.exitRevert()
                    expect(backend.hasCodeRequests).to(equal([address, address]))
                    expect(backend.codeHashRequests).to(beEmpty())
                    expect(backend.codeRequests).to(beEmpty())
                }

                it("hashes local code once and handles removal without stale backend hashes") {
                    let backend = MockBackend()
                    backend.codeHashes[address] = stop

                    let state = MemoryState(backend: backend, hardFork: .Prague)
                    expect(state.exists(address: address)).to(beTrue())
                    state.setCode(address: address, code: [0x61, 0x62, 0x63])

                    expect(state.accounts[address]?.codeHash).to(equal(abc))
                    expect(state.codeHash(address: address)).to(equal(abc))
                    expect(state.isEmpty(address: address)).to(beFalse())

                    state.setCode(address: address, code: [])
                    expect(state.codeHash(address: address)).to(equal(.KECCAK_EMPTY))
                    expect(state.isEmpty(address: address)).to(beTrue())
                    expect(state.incNonce(address: address)).to(beSuccess())
                    expect(state.isEmpty(address: address)).to(beFalse())
                    expect(backend.basicRequests).to(equal([address]))
                    expect(backend.hasCodeRequests).to(beEmpty())
                    expect(backend.codeHashRequests).to(beEmpty())
                    expect(backend.codeRequests).to(beEmpty())
                }

                it("inherits code hashes and restores them after commit or revert") {
                    for commit in [true, false] {
                        let backend = MockBackend()
                        backend.codeHashes[address] = .KECCAK_EMPTY

                        let state = MemoryState(backend: backend, hardFork: .Prague)
                        state.setCode(address: address, code: [0x61, 0x62, 0x63])
                        state.enter(isStatic: false)

                        expect(state.codeHash(address: address)).to(equal(abc))
                        expect(state.incNonce(address: address)).to(beSuccess())
                        expect(state.codeHash(address: address)).to(equal(abc))

                        state.setCode(address: address, code: [0x00])
                        expect(state.codeHash(address: address)).to(equal(stop))

                        if commit {
                            state.exitCommit()
                        } else {
                            state.exitRevert()
                        }

                        expect(state.codeHash(address: address)).to(equal(commit ? stop : abc))
                        expect(backend.codeHashRequests).to(beEmpty())
                        expect(backend.codeRequests).to(beEmpty())
                    }
                }

                it("restores absence after reverted creation and keeps code until deletion is applied") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Prague)
                    expect(state.isEmpty(address: address)).to(beTrue())

                    state.enter(isStatic: false)
                    state.setCode(address: address, code: [0x00])
                    state.setCreated(address: address)
                    state.setDeleted(address: address)

                    expect(state.codeHash(address: address)).to(equal(stop))
                    expect(state.isEmpty(address: address)).to(beFalse())

                    state.exitRevert()
                    expect(state.codeHash(address: address)).to(equal(.KECCAK_EMPTY))
                    expect(state.isEmpty(address: address)).to(beTrue())
                    expect(backend.hasCodeRequests).to(equal([address]))
                    expect(backend.codeHashRequests).to(equal([address]))
                    expect(backend.codeRequests).to(beEmpty())
                    expect(state.accounts).to(beEmpty())
                    expect(state.deletes).to(beEmpty())
                    expect(state.creates).to(beEmpty())
                }
            }

            context("isEmpty logic") {
                let addr1 = H160(from: [UInt8](repeating: 0x01, count: 20))
                let addr2 = H160(from: [UInt8](repeating: 0x02, count: 20))

                it("should identify empty accounts correctly") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)

                    // Account with balance is not empty
                    state.accounts[addr1] = StateAccount(basic: BasicAccount(balance: U256(from: 1), nonce: 0), code: nil, reset: false)
                    expect(state.isEmpty(address: addr1)).to(beFalse())

                    // Account with no balance, no nonce, and empty code is empty
                    state.accounts[addr2] = StateAccount(basic: BasicAccount(balance: .ZERO, nonce: 0), code: [], reset: false)
                    expect(state.isEmpty(address: addr2)).to(beTrue())
                }

                it("should determine if account is empty correctly") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)

                    // 1. Locally known: Has Balance
                    state.accounts[addr1] = StateAccount(basic: BasicAccount(balance: U256(from: 1), nonce: 0), code: [], reset: false)
                    expect(state.isEmpty(address: addr1)).to(beFalse())

                    // 2. Locally known: Has Nonce
                    state.accounts[addr1] = StateAccount(basic: BasicAccount(balance: .ZERO, nonce: 1), code: [], reset: false)
                    expect(state.isEmpty(address: addr1)).to(beFalse())

                    // 3. Locally known: Has Code
                    state.accounts[addr1] = StateAccount(basic: BasicAccount(balance: .ZERO, nonce: 0), code: [0x00], reset: false)
                    expect(state.isEmpty(address: addr1)).to(beFalse())

                    // 4. Locally known: Empty
                    state.accounts[addr1] = StateAccount(basic: BasicAccount(balance: .ZERO, nonce: 0), code: [], reset: false)
                    expect(state.isEmpty(address: addr1)).to(beTrue())

                    // 5. Locally known: Empty with code nil
                    state.accounts[addr1] = StateAccount(basic: BasicAccount(balance: .ZERO, nonce: 0), code: nil, reset: false)
                    expect(state.isEmpty(address: addr1)).to(beTrue())

                    // Not cashed
                    expect(state.isEmpty(address: backend.sender)).to(beFalse())
                    expect(state.isEmpty(address: addr2)).to(beTrue())
                    expect(backend.hasCodeRequests).to(equal([addr1, addr2]))
                    expect(backend.codeHashRequests).to(beEmpty())
                    expect(backend.codeRequests).to(beEmpty())
                }

                it("decides by whether the backend has code, without loading or hashing it, and only for zero balance and nonce") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)
                    backend.codes[addr1] = [0x00]
                    backend.codeHashes[addr1] = .KECCAK_EMPTY
                    expect(state.isEmpty(address: addr1)).to(beTrue())

                    backend.codeHashes[addr1] = nil
                    expect(state.isEmpty(address: addr1)).to(beFalse())

                    backend.accounts[addr1] = BasicAccount(balance: U256(from: 1), nonce: 0)
                    expect(state.isEmpty(address: addr1)).to(beFalse())
                    expect(backend.hasCodeRequests).to(equal([addr1, addr1]))
                    expect(backend.codeHashRequests).to(beEmpty())
                    expect(backend.codeRequests).to(beEmpty())
                }
            }

            context("TStorage Management") {
                let key1 = H256(from: U256(from: 10).toBigEndian)
                let val1 = H256(from: [UInt8](repeating: 0xf2, count: 32))

                it("should handle tstorage for current state") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)

                    expect(state.knownTStorage(address: backend.address1, key: key1)).to(beNil())
                    expect(state.getTStorage(address: backend.address1, key: key1)).to(equal(H256.ZERO))

                    state.setTStorage(address: backend.address1, key: key1, value: val1)
                    expect(state.knownTStorage(address: backend.address1, key: key1)).to(equal(val1))
                    expect(state.getTStorage(address: backend.address1, key: key1)).to(equal(val1))
                }

                it("should handle tstorage for substate") {
                    let backend = MockBackend()
                    let parentState = MemoryState(backend: backend, hardFork: .Berlin)
                    let childState = MemoryState(metadata: parentState.metadata.spitChild(isStatic: false), backend: backend)
                    childState.parent = parentState

                    expect(parentState.knownTStorage(address: backend.sender, key: backend.storageKey1)).to(beNil())
                    expect(childState.knownTStorage(address: backend.sender, key: backend.storageKey1)).to(beNil())
                    expect(parentState.getTStorage(address: backend.sender, key: key1)).to(equal(H256.ZERO))
                    expect(childState.getTStorage(address: backend.sender, key: key1)).to(equal(H256.ZERO))

                    parentState.setTStorage(address: backend.sender, key: key1, value: val1)
                    expect(parentState.knownTStorage(address: backend.sender, key: key1)).to(equal(val1))
                    expect(childState.knownTStorage(address: backend.sender, key: key1)).to(equal(val1))
                    expect(parentState.getTStorage(address: backend.sender, key: key1)).to(equal(val1))
                    expect(childState.getTStorage(address: backend.sender, key: key1)).to(equal(val1))

                    let val2 = H256(from: [UInt8](repeating: 0xee, count: 32))

                    childState.setTStorage(address: backend.sender, key: key1, value: val2)
                    expect(parentState.knownTStorage(address: backend.sender, key: key1)).to(equal(val1))
                    expect(childState.knownTStorage(address: backend.sender, key: key1)).to(equal(val2))
                    expect(parentState.getTStorage(address: backend.sender, key: key1)).to(equal(val1))
                    expect(childState.getTStorage(address: backend.sender, key: key1)).to(equal(val2))
                }
            }

            context("Authorization list") {
                let addr1 = H160(from: [UInt8](repeating: 0x01, count: 20))
                let addr2 = H160(from: [UInt8](repeating: 0x02, count: 20))

                it("getAuthorityTargetRecursive with substate") {
                    let backend = MockBackend()
                    let parentState = MemoryState(backend: backend, hardFork: .Berlin)
                    let childState = MemoryState(metadata: parentState.metadata.spitChild(isStatic: false), backend: backend)
                    childState.parent = parentState

                    expect(parentState.getAuthorityTargetRecursive(authority: addr1)).to(beNil())
                    expect(childState.getAuthorityTargetRecursive(authority: addr1)).to(beNil())
                    expect(parentState.getAuthorityTargetRecursive(authority: addr2)).to(beNil())
                    expect(childState.getAuthorityTargetRecursive(authority: addr2)).to(beNil())

                    parentState.metadata.addAuthority(authority: addr1, address: addr2)
                    childState.metadata.addAuthority(authority: addr2, address: addr1)

                    expect(parentState.getAuthorityTargetRecursive(authority: addr1)).to(equal(addr2))
                    expect(childState.getAuthorityTargetRecursive(authority: addr1)).to(equal(addr2))
                    expect(parentState.getAuthorityTargetRecursive(authority: addr2)).to(beNil())
                    expect(childState.getAuthorityTargetRecursive(authority: addr2)).to(equal(addr1))

                    expect(parentState.getAuthorityTarget(authority: addr1)).to(equal(addr2))
                    expect(childState.getAuthorityTarget(authority: addr1)).to(equal(addr2))
                    expect(parentState.getAuthorityTarget(authority: addr2)).to(beNil())
                    expect(childState.getAuthorityTarget(authority: addr2)).to(equal(addr1))
                }

                it("inherits parent delegations and keeps child delegations local") {
                    let backend = MockBackend()
                    let parentState = MemoryState(backend: backend, hardFork: .Berlin)
                    let childState = MemoryState(metadata: parentState.metadata.spitChild(isStatic: false), backend: backend)
                    childState.parent = parentState

                    expect(parentState.getAuthorityTarget(authority: addr1)).to(beNil())
                    expect(parentState.getAuthorityTarget(authority: addr2)).to(beNil())

                    var code: [UInt8] = [0xef, 0x01, 0x00]
                    code.append(contentsOf: addr2.BYTES)
                    parentState.setCode(address: addr1, code: code)

                    var code2: [UInt8] = [0xef, 0x01, 0x00]
                    code2.append(contentsOf: addr1.BYTES)
                    childState.setCode(address: addr2, code: code2)

                    // After delegation address detected - set authority, also available for child
                    expect(parentState.getAuthorityTarget(authority: addr1)).to(equal(addr2))
                    expect(childState.getAuthorityTarget(authority: addr1)).to(equal(addr2))

                    expect(parentState.getAuthorityTarget(authority: addr2)).to(beNil())
                    expect(childState.getAuthorityTarget(authority: addr2)).to(equal(addr1))
                }

                it("checks whether the delegated target is cold in the child") {
                    let backend = MockBackend()
                    let parentState = MemoryState(backend: backend, hardFork: .Berlin)
                    let childState = MemoryState(metadata: parentState.metadata.spitChild(isStatic: false), backend: backend)
                    childState.parent = parentState

                    expect(parentState.isAuthorityCold(address: addr1)).to(beNil())
                    expect(childState.isAuthorityCold(address: addr1)).to(beNil())
                    parentState.metadata.accessAddress(addr2)
                    expect(parentState.isAuthorityCold(address: addr1)).to(beNil())

                    parentState.metadata.addAuthority(authority: addr1, address: addr2)
                    expect(parentState.isAuthorityCold(address: addr1)).to(beFalse())
                    expect(childState.isAuthorityCold(address: addr1)).to(beFalse())

                    expect(parentState.isAuthorityCold(address: addr2)).to(beNil())
                    expect(childState.isAuthorityCold(address: addr2)).to(beNil())

                    childState.metadata.addAuthority(authority: addr2, address: addr1)
                    expect(parentState.isAuthorityCold(address: addr2)).to(beNil())
                    expect(childState.isAuthorityCold(address: addr2)).to(beTrue())

                    childState.metadata.accessAddress(addr1)
                    expect(childState.isAuthorityCold(address: addr2)).to(beFalse())
                }
            }

            context("Cold/Warm Access (EIP-2929)") {
                let addr1 = H160(from: [UInt8](repeating: 0x01, count: 20))
                let addr2 = H160(from: [UInt8](repeating: 0x02, count: 20))
                let key1 = H256(from: U256(from: 10).toBigEndian)
                let key2 = H256(from: U256(from: 20).toBigEndian)

                it("should correctly identify cold vs warm addresses") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)

                    // Initially cold
                    expect(state.isCold(addr1)).to(beTrue())

                    // Mark as accessed
                    state.metadata.accessAddress(addr1)

                    expect(state.isCold(addr1)).to(beFalse())
                }

                it("checks parent states for a warm address") {
                    let backend = MockBackend()
                    let parentState = MemoryState(backend: backend, hardFork: .Berlin)
                    parentState.metadata.accessAddress(addr1)

                    let childState = MemoryState(metadata: parentState.metadata.spitChild(isStatic: false), backend: backend)
                    childState.parent = parentState

                    // addr1 is warm because it's accessed in parent
                    expect(childState.isCold(addr1)).to(beFalse())
                    // addr2 is cold everywhere
                    expect(childState.isCold(addr2)).to(beTrue())
                }

                it("treats addresses and storage as cold without an access journal") {
                    let backend = MockBackend()
                    // Frontier hardFork => metadata.accessed is nil
                    let state = MemoryState(backend: backend, hardFork: .Frontier)
                    expect(state.metadata.accessedData()).to(beNil())

                    // With no accessed data, every address is treated as cold
                    expect(state.isCold(addr1)).to(beTrue())
                    expect(state.isStorageCold(address: addr1, key: key1)).to(beTrue())
                }

                it("should correctly identify cold vs warm storage slots") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)

                    // Initially cold
                    expect(state.isStorageCold(address: addr1, key: key1)).to(beTrue())

                    // Mark a different slot accessed - the original one stays cold
                    state.metadata.accessStorage(address: addr1, key: key2)
                    expect(state.isStorageCold(address: addr1, key: key1)).to(beTrue())

                    // Mark target slot accessed - it becomes warm
                    state.metadata.accessStorage(address: addr1, key: key1)
                    expect(state.isStorageCold(address: addr1, key: key1)).to(beFalse())
                }

                it("checks parent states for a warm storage slot") {
                    let backend = MockBackend()
                    let parentState = MemoryState(backend: backend, hardFork: .Berlin)
                    parentState.metadata.accessStorage(address: addr1, key: key1)

                    let childState = MemoryState(metadata: parentState.metadata.spitChild(isStatic: false), backend: backend)
                    childState.parent = parentState

                    // Storage slot in parent is warm for the child as well
                    expect(childState.isStorageCold(address: addr1, key: key1)).to(beFalse())
                    // Different slot/address remains cold
                    expect(childState.isStorageCold(address: addr1, key: key2)).to(beTrue())
                    expect(childState.isStorageCold(address: addr2, key: key1)).to(beTrue())
                }
            }

            context("State Transitions (Enter/Exit)") {
                let addr1 = H160(from: [UInt8](repeating: 0x01, count: 20))
                let addr2 = H160(from: [UInt8](repeating: 0x02, count: 20))
                let key1 = H256(from: U256(from: 10).toBigEndian)
                let key2 = H256(from: U256(from: 20).toBigEndian)
                let val1 = H256(from: [UInt8](repeating: 0xaa, count: 32))
                let val2 = H256(from: [UInt8](repeating: 0xbb, count: 32))
                let val3 = H256(from: [UInt8](repeating: 0xcc, count: 32))

                // Depth 1024 is the EVM boundary. A longer chain built directly through MemoryState
                // also stresses lookups whose recursive calls used less stack per frame.
                for depth: UInt in [1024, 8192] {
                    it("reads and releases open journals at depth \(depth) on a 512 KiB stack") {
                        let beforeBerlin = HardFork.allCases.prefix(while: { $0 != .Berlin })
                        expect(beforeBerlin.last).to(equal(.Istanbul))
                        expect(HardFork.allCases.dropFirst(beforeBerlin.count).first).to(equal(.Berlin))

                        let finished = DispatchSemaphore(value: 0)
                        let worker = Thread {
                            defer { finished.signal() }
                            for fork in HardFork.allCases {
                                let detail = "fork \(fork), depth \(depth)"
                                weak var root: MemoryState?
                                do {
                                    let backend = MockBackend()
                                    backend.storages[.ZERO] = [key1: val3]
                                    let state = MemoryState(backend: backend, hardFork: fork)
                                    state.resetStorage(address: .ZERO)
                                    state.deposit(address: addr1, value: U256(from: 42))
                                    state.setStorage(address: addr1, key: key1, value: val1)
                                    state.setTStorage(address: addr1, key: key1, value: val2)
                                    state.metadata.accessAddress(addr1)
                                    state.metadata.accessStorage(address: addr2, key: key1)
                                    state.setCreated(address: addr1)
                                    state.setDeleted(address: addr2)

                                    // The transaction root has no depth. Its first child has depth zero.
                                    state.enter(isStatic: false)
                                    root = state.parent
                                    expect(root).toNot(beNil(), description: detail)
                                    for _ in 0 ..< depth {
                                        state.enter(isStatic: false)
                                    }

                                    expect(state.metadata.depth).to(equal(depth), description: detail)
                                    expect(state.knownAccount(addr1)?.basic.balance).to(equal(U256(from: 42)), description: detail)
                                    expect(state.knownAccount(addr2)).to(beNil(), description: detail)
                                    expect(state.knownStorage(address: addr1, key: key1)).to(equal(val1), description: detail)
                                    expect(state.knownStorage(address: addr1, key: key2)).to(beNil(), description: detail)
                                    expect(state.knownStorage(address: .ZERO, key: key1)).to(equal(H256.ZERO), description: detail)
                                    expect(state.originalStorage(address: .ZERO, index: key1)).to(equal(H256.ZERO), description: detail)
                                    expect(backend.storageRequests).to(equal(0), description: detail)
                                    expect(state.originalStorage(address: backend.sender, index: key1)).to(equal(H256(from: U256(from: 555))), description: detail)
                                    expect(backend.storageRequests).to(equal(1), description: detail)
                                    expect(state.knownTStorage(address: addr1, key: key1)).to(equal(val2), description: detail)
                                    expect(state.knownTStorage(address: addr1, key: key2)).to(beNil(), description: detail)
                                    expect(state.isCold(addr1)).to(equal(beforeBerlin.contains(fork)), description: detail)
                                    expect(state.isCold(addr2)).to(beTrue(), description: detail)
                                    expect(state.isStorageCold(address: addr2, key: key1)).to(equal(beforeBerlin.contains(fork)), description: detail)
                                    expect(state.isStorageCold(address: addr2, key: key2)).to(beTrue(), description: detail)
                                    expect(state.isCreated(addr1)).to(beTrue(), description: detail)
                                    expect(state.isCreated(addr2)).to(beFalse(), description: detail)
                                    expect(state.isDeleted(addr2)).to(beTrue(), description: detail)
                                    expect(state.isDeleted(addr1)).to(beFalse(), description: detail)
                                }
                                expect(root).to(beNil(), description: detail)
                            }
                        }
                        worker.stackSize = 512 * 1024
                        worker.start()
                        // Keep this example active until the worker has finished all its assertions.
                        finished.wait()
                    }
                }

                it("keeps the ancestors of a separately retained frame when releasing its children") {
                    for fork in HardFork.allCases {
                        var state: MemoryState? = MemoryState(backend: MockBackend(), hardFork: fork)
                        state?.setStorage(address: addr1, key: key1, value: val1)
                        for _ in 0 ..< 3 {
                            state?.enter(isStatic: false)
                        }

                        let shared = state?.parent?.parent
                        weak var child: MemoryState?
                        child = state?.parent
                        expect(child).toNot(beNil(), description: "fork \(fork)")
                        state = nil

                        expect(child).to(beNil(), description: "fork \(fork)")
                        expect(shared?.knownStorage(address: addr1, key: key1)).to(equal(val1), description: "fork \(fork)")
                    }
                }

                it("keeps the nearest writes and stops at an older reset even through a touched account") {
                    for fork in HardFork.allCases {
                        let detail = "fork \(fork)"
                        let backend = MockBackend()
                        let address = backend.sender
                        let state = MemoryState(backend: backend, hardFork: fork)
                        state.touch(address: address)
                        state.setStorage(address: address, key: key1, value: val1)
                        state.setStorage(address: address, key: key2, value: val1)
                        state.setTStorage(address: address, key: key1, value: val1)
                        state.setTStorage(address: address, key: key2, value: val2)
                        state.enter(isStatic: false)
                        state.resetStorage(address: address)
                        state.setStorage(address: address, key: key2, value: val3)
                        state.enter(isStatic: false)
                        state.resetBalance(address: address)
                        state.setTStorage(address: address, key: key1, value: .ZERO)
                        state.enter(isStatic: false)

                        expect(state.knownAccount(address)?.basic.balance).to(equal(U256.ZERO), description: detail)
                        expect(state.knownStorage(address: address, key: key1)).to(equal(H256.ZERO), description: detail)
                        expect(state.knownStorage(address: address, key: key2)).to(equal(val3), description: detail)
                        expect(state.originalStorage(address: address, index: key1)).to(equal(H256.ZERO), description: detail)
                        expect(backend.storageRequests).to(equal(0), description: detail)
                        expect(state.knownTStorage(address: address, key: key1)).to(equal(H256.ZERO), description: detail)
                        expect(state.knownTStorage(address: address, key: key2)).to(equal(val2), description: detail)
                    }
                }

                it("shadows root values halfway down the call chain and restores them on revert") {
                    let beforeBerlin = HardFork.allCases.prefix(while: { $0 != .Berlin })
                    expect(beforeBerlin.last).to(equal(.Istanbul))
                    expect(HardFork.allCases.dropFirst(beforeBerlin.count).first).to(equal(.Berlin))
                    for fork in HardFork.allCases {
                        let detail = "fork \(fork)"
                        let backend = MockBackend()
                        let state = MemoryState(backend: backend, hardFork: fork)
                        let address = backend.sender
                        state.touch(address: address)
                        state.setStorage(address: address, key: key1, value: val1)
                        state.setTStorage(address: address, key: key1, value: val2)

                        for _ in 0 ... 512 {
                            state.enter(isStatic: false)
                        }

                        state.deposit(address: address, value: U256(from: 1))
                        state.resetStorage(address: address)
                        state.setStorage(address: address, key: key2, value: val3)
                        state.setTStorage(address: address, key: key1, value: .ZERO)
                        state.metadata.accessAddress(address)
                        state.metadata.accessStorage(address: address, key: key1)
                        state.setCreated(address: addr1)
                        state.setDeleted(address: addr2)

                        for _ in 0 ..< 512 {
                            state.enter(isStatic: true)
                        }

                        expect(state.metadata.depth).to(equal(1024), description: detail)
                        expect(state.knownAccount(address)?.basic.balance).to(equal(U256(from: 3004)), description: detail)
                        expect(state.knownStorage(address: address, key: key1)).to(equal(H256.ZERO), description: detail)
                        expect(state.knownStorage(address: address, key: key2)).to(equal(val3), description: detail)
                        expect(state.originalStorage(address: address, index: key1)).to(equal(H256.ZERO), description: detail)
                        expect(backend.storageRequests).to(equal(0), description: detail)
                        expect(state.knownTStorage(address: address, key: key1)).to(equal(H256.ZERO), description: detail)
                        expect(state.isCold(address)).to(equal(beforeBerlin.contains(fork)), description: detail)
                        expect(state.isStorageCold(address: address, key: key1)).to(equal(beforeBerlin.contains(fork)), description: detail)
                        expect(state.isCreated(addr1)).to(beTrue(), description: detail)
                        expect(state.isDeleted(addr2)).to(beTrue(), description: detail)

                        // Discard the empty static frames and the frame that made the changes.
                        for _ in 0 ... 512 {
                            state.exitRevert()
                        }

                        expect(state.metadata.depth).to(equal(511), description: detail)
                        expect(state.knownAccount(address)?.basic.balance).to(equal(U256(from: 3003)), description: detail)
                        expect(state.knownStorage(address: address, key: key1)).to(equal(val1), description: detail)
                        expect(state.knownStorage(address: address, key: key2)).to(beNil(), description: detail)
                        expect(state.originalStorage(address: address, index: key1)).to(equal(H256(from: U256(from: 555))), description: detail)
                        expect(backend.storageRequests).to(equal(1), description: detail)
                        expect(state.knownTStorage(address: address, key: key1)).to(equal(val2), description: detail)
                        expect(state.isCold(address)).to(beTrue(), description: detail)
                        expect(state.isStorageCold(address: address, key: key1)).to(beTrue(), description: detail)
                        expect(state.isCreated(addr1)).to(beFalse(), description: detail)
                        expect(state.isDeleted(addr2)).to(beFalse(), description: detail)
                    }
                }

                it("reads the grandparent's balance and account flags through an untouched parent") {
                    for fork in HardFork.allCases {
                        let backend = MockBackend()
                        let state = MemoryState(backend: backend, hardFork: fork)
                        state.deposit(address: backend.sender, value: U256(from: 1000))
                        state.setCreated(address: addr1)
                        state.setDeleted(address: addr2)

                        state.enter(isStatic: false)
                        state.enter(isStatic: false)

                        expect(state.basic(address: backend.sender).balance).to(equal(U256(from: 4003)))
                        expect(backend.basicRequests).to(equal([backend.sender]))
                        expect(state.isCreated(addr1)).to(beTrue())
                        expect(state.isDeleted(addr1)).to(beFalse())
                        expect(state.isDeleted(addr2)).to(beTrue())
                        expect(state.isCreated(addr2)).to(beFalse())
                    }
                }

                it("copies the grandparent's account on the first write through an untouched parent") {
                    let code: [UInt8] = [0xfe]
                    let hash = code.withUnsafeBytes { Keccak256.hash($0) }
                    for fork in HardFork.allCases {
                        let detail = "fork \(fork)"
                        let backend = MockBackend()
                        let sender = backend.sender
                        let state = MemoryState(backend: backend, hardFork: fork)
                        state.deposit(address: sender, value: U256(from: 1000))
                        let increment = state.incNonce(address: sender)
                        expect(increment).to(beSuccess(), description: detail)
                        state.setCode(address: sender, code: code)
                        state.resetStorage(address: sender)
                        backend.basicRequests = []

                        state.enter(isStatic: false)
                        state.enter(isStatic: false)
                        state.deposit(address: sender, value: U256(from: 1))

                        let original = BasicAccount(balance: U256(from: 4003), nonce: 11)
                        let updated = BasicAccount(balance: U256(from: 4004), nonce: 11)
                        expect(state.accounts[sender]?.basic).to(equal(updated), description: detail)
                        expect(state.accounts[sender]?.code).to(equal(code), description: detail)
                        expect(state.accounts[sender]?.codeHash).to(equal(hash), description: detail)
                        expect(state.accounts[sender]?.reset).to(beFalse(), description: detail)
                        expect(state.parent?.accounts[sender]).to(beNil(), description: detail)
                        expect(state.parent?.parent?.accounts[sender]?.basic).to(equal(original), description: detail)

                        state.exitCommit()
                        expect(state.accounts[sender]?.basic).to(equal(updated), description: detail)
                        expect(state.parent?.accounts[sender]?.basic).to(equal(original), description: detail)

                        state.exitCommit()
                        expect(state.basic(address: sender)).to(equal(updated), description: detail)
                        expect(state.code(address: sender)).to(equal(code), description: detail)
                        expect(state.codeHash(address: sender)).to(equal(hash), description: detail)
                        expect(state.accounts[sender]?.reset).to(beTrue(), description: detail)
                        expect(backend.basicRequests).to(beEmpty(), description: detail)
                        expect(backend.codeRequests).to(beEmpty(), description: detail)
                        expect(backend.codeHashRequests).to(beEmpty(), description: detail)
                    }
                }

                it("inherits the grandparent's warm address and exact storage slot from Berlin") {
                    let preBerlin = HardFork.allCases.prefix(while: { $0 != .Berlin })
                    for fork in HardFork.allCases {
                        let state = MemoryState(backend: MockBackend(), hardFork: fork)
                        state.metadata.accessAddress(addr1)
                        state.metadata.accessStorage(address: addr2, key: key1)

                        state.enter(isStatic: false)
                        state.enter(isStatic: false)

                        expect(state.isCold(addr1)).to(equal(preBerlin.contains(fork)))
                        expect(state.isCold(addr2)).to(beTrue())
                        expect(state.isStorageCold(address: addr2, key: key1)).to(equal(preBerlin.contains(fork)))
                        expect(state.isStorageCold(address: addr1, key: key1)).to(beTrue())
                        expect(state.isStorageCold(address: addr2, key: key2)).to(beTrue())
                    }
                }

                it("inherits a transient slot through an empty parent and after the parent writes a different key") {
                    for fork in HardFork.allCases.drop(while: { $0 != .Cancun }) {
                        let state = MemoryState(backend: MockBackend(), hardFork: fork)
                        state.setTStorage(address: addr1, key: key1, value: val1)
                        state.enter(isStatic: false)
                        state.enter(isStatic: false)

                        expect(state.getTStorage(address: addr1, key: key1)).to(equal(val1))
                        expect(state.getTStorage(address: addr1, key: key2)).to(equal(H256.ZERO))

                        state.exitRevert()
                        state.setTStorage(address: addr1, key: key2, value: val2)
                        state.enter(isStatic: false)

                        expect(state.getTStorage(address: addr1, key: key1)).to(equal(val1), description: "\(fork)")
                        expect(state.getTStorage(address: addr1, key: key2)).to(equal(val2), description: "\(fork)")
                    }
                }

                it("uses the grandparent's cached delegation through an untouched parent") {
                    for fork in HardFork.allCases.drop(while: { $0 != .Prague }) {
                        let backend = MockBackend()
                        let state = MemoryState(backend: backend, hardFork: fork)
                        state.metadata.addAuthority(authority: addr1, address: addr2)
                        state.enter(isStatic: false)
                        state.enter(isStatic: false)

                        expect(state.getAuthorityTarget(authority: addr1)).to(equal(addr2))
                        expect(backend.codeRequests).to(beEmpty())
                    }
                }

                it("reads the nearest values and rolls back an inner commit when the outer frame reverts") {
                    for fork in HardFork.allCases.drop(while: { $0 != .Prague }) {
                        let backend = MockBackend()
                        let state = MemoryState(backend: backend, hardFork: fork)
                        let authority = backend.coinBase
                        state.deposit(address: addr1, value: U256(from: 10))
                        state.setTStorage(address: addr1, key: key1, value: val1)
                        state.metadata.addAuthority(authority: authority, address: addr1)

                        state.enter(isStatic: false)
                        state.deposit(address: addr1, value: U256(from: 20))
                        state.setTStorage(address: addr1, key: key1, value: val2)
                        state.metadata.addAuthority(authority: authority, address: addr2)

                        state.enter(isStatic: false)
                        expect(state.basic(address: addr1).balance).to(equal(U256(from: 30)))
                        expect(state.getTStorage(address: addr1, key: key1)).to(equal(val2))
                        expect(state.getAuthorityTarget(authority: authority)).to(equal(addr2))

                        state.deposit(address: addr1, value: U256(from: 40))
                        state.setTStorage(address: addr1, key: key1, value: .ZERO)
                        state.metadata.addAuthority(authority: authority, address: backend.sender)
                        state.metadata.accessAddress(addr1)
                        state.metadata.accessStorage(address: addr2, key: key2)
                        state.setCreated(address: addr1)
                        state.setDeleted(address: addr2)
                        state.exitCommit()

                        expect(state.basic(address: addr1).balance).to(equal(U256(from: 70)))
                        expect(state.getTStorage(address: addr1, key: key1)).to(equal(H256.ZERO))
                        expect(state.getAuthorityTarget(authority: authority)).to(equal(backend.sender))
                        expect(state.isCold(addr1)).to(beFalse())
                        expect(state.isStorageCold(address: addr2, key: key2)).to(beFalse())
                        expect(state.isCreated(addr1)).to(beTrue())
                        expect(state.isDeleted(addr2)).to(beTrue())

                        state.exitRevert()

                        expect(state.basic(address: addr1).balance).to(equal(U256(from: 10)))
                        expect(state.getTStorage(address: addr1, key: key1)).to(equal(val1))
                        expect(state.getAuthorityTarget(authority: authority)).to(equal(addr1))
                        expect(state.isCold(addr1)).to(beTrue())
                        expect(state.isStorageCold(address: addr2, key: key2)).to(beTrue())
                        expect(state.isCreated(addr1)).to(beFalse())
                        expect(state.isDeleted(addr2)).to(beFalse())
                    }
                }

                it("should swap state correctly on enter") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)
                    state.log(address: addr1, topics: [], data: [1, 2, 3])
                    state.enter(isStatic: false)

                    expect(state.parent).toNot(beNil())
                    expect(state.logs).to(beEmpty()) // New substate has empty logs
                    expect(state.parent?.logs.count).to(equal(1)) // Old logs moved to parent
                    expect(state.metadata.depth).to(equal(0))
                    expect(state.parent?.metadata.depth).to(beNil())
                }

                it("should restore and merge state on exitCommit") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)
                    state.enter(isStatic: false)

                    state.log(address: addr1, topics: [], data: [0xaa])
                    state.setCreated(address: addr2)

                    state.exitCommit()

                    expect(state.parent).to(beNil())
                    expect(state.logs.count).to(equal(1))
                    expect(state.isCreated(addr2)).to(beTrue())
                }

                let exits: [(name: String, apply: @Sendable (MemoryState) -> Void, keepsChild: Bool)] = [
                    ("exitCommit", { $0.exitCommit() }, true),
                    ("exitRevert", { $0.exitRevert() }, false),
                ]
                for exit in exits {
                    it("preserves the correct warm entries and deletions after \(exit.name)") {
                        let journalForks = HardFork.allCases.drop(while: { $0 != .Berlin })
                        for fork in HardFork.allCases {
                            let detail = "fork \(fork)"
                            let state = MemoryState(backend: MockBackend(), hardFork: fork)
                            state.metadata.accessAddress(addr1)
                            state.metadata.accessStorage(address: addr1, key: key1)
                            state.setDeleted(address: addr1)

                            state.enter(isStatic: false)
                            state.metadata.accessAddress(addr2)
                            state.metadata.accessStorage(address: addr1, key: key2)
                            state.setDeleted(address: addr2)

                            exit.apply(state)

                            let hasJournal = journalForks.contains(fork)
                            expect(state.metadata.hardFork).to(equal(fork), description: detail)
                            expect(state.parent).to(beNil(), description: detail)
                            expect(state.isCold(addr1)).to(equal(!hasJournal), description: detail)
                            expect(state.isCold(addr2)).to(equal(!(hasJournal && exit.keepsChild)), description: detail)
                            expect(state.isStorageCold(address: addr1, key: key1)).to(equal(!hasJournal), description: detail)
                            expect(state.isStorageCold(address: addr1, key: key2)).to(equal(!(hasJournal && exit.keepsChild)), description: detail)
                            expect(state.isDeleted(addr1)).to(beTrue(), description: detail)
                            expect(state.isDeleted(addr2)).to(equal(exit.keepsChild), description: detail)
                        }
                    }
                }

                it("should merge accounts, storages, tstorages on exitCommit and clear storages for reset accounts") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)

                    // Pre-populate parent with data that should be merged/overwritten by child
                    state.accounts[addr1] = StateAccount(basic: BasicAccount(balance: U256(from: 100), nonce: 1), code: nil, reset: false)
                    state.setStorage(address: addr1, key: key1, value: val1)
                    state.setTStorage(address: addr1, key: key1, value: val1)
                    state.setDeleted(address: addr1)

                    state.enter(isStatic: false)

                    // Substate: same address with reset flag, must clear parent storage on exit
                    state.accounts[addr1] = StateAccount(basic: BasicAccount(balance: U256(from: 200), nonce: 2), code: nil, reset: true)
                    // Substate: storage on same address, but parent storages are wiped due to reset, then merged from substate (else branch)
                    state.setStorage(address: addr1, key: key2, value: val2)
                    // Substate: tstorage merging on the same address (else branch)
                    state.setTStorage(address: addr1, key: key2, value: val2)
                    // Substate: storage on a fresh address (then branch)
                    state.setStorage(address: addr2, key: key1, value: val3)
                    // Substate: tstorage on a fresh address (then branch)
                    state.setTStorage(address: addr2, key: key1, value: val3)
                    state.setCreated(address: addr2)

                    state.exitCommit()

                    expect(state.parent).to(beNil())
                    // Account merge: parent's addr1 overridden by substate (and reset)
                    expect(state.accounts[addr1]?.basic.balance).to(equal(U256(from: 200)))
                    expect(state.accounts[addr1]?.reset).to(beTrue())
                    // Reset removed parent storage for addr1, then substate addr1 storage was merged in
                    expect(state.storages[addr1]?[key1]).to(beNil())
                    expect(state.storages[addr1]?[key2]).to(equal(val2))
                    // New address storage merged in (then branch)
                    expect(state.storages[addr2]?[key1]).to(equal(val3))
                    // TStorages merged: addr1 (else - same address) and addr2 (then - new address)
                    expect(state.tstorages[addr1]?[key1]).to(equal(val1))
                    expect(state.tstorages[addr1]?[key2]).to(equal(val2))
                    expect(state.tstorages[addr2]?[key1]).to(equal(val3))
                    // Sets merged
                    expect(state.deletes).to(contain(addr1))
                    expect(state.creates).to(contain(addr2))
                }

                it("should merge storages and tstorages with conflict resolution on exitCommit") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)

                    // Parent: storage at addr1[key1]=val1, addr1[key2]=val1, tstorage addr1[key1]=val1
                    state.setStorage(address: addr1, key: key1, value: val1)
                    state.setStorage(address: addr1, key: key2, value: val1)
                    state.setTStorage(address: addr1, key: key1, value: val1)

                    state.enter(isStatic: false)

                    // Substate: same address, no reset flag => parent storage NOT cleared
                    // - same key (key1): conflict, child wins
                    // - new key on existing tstorage: must hit else branch with merge closure
                    state.setStorage(address: addr1, key: key1, value: val2)
                    state.setTStorage(address: addr1, key: key1, value: val2)

                    state.exitCommit()

                    expect(state.parent).to(beNil())
                    // Storage merge: parent's untouched key2 preserved, key1 overwritten by substate
                    expect(state.storages[addr1]?[key1]).to(equal(val2))
                    expect(state.storages[addr1]?[key2]).to(equal(val1))
                    // TStorage merge: same-key conflict - substate wins
                    expect(state.tstorages[addr1]?[key1]).to(equal(val2))
                }

                it("restores the parent journal on exitRevert") {
                    let state = MemoryState(backend: MockBackend(), hardFork: .Berlin)

                    // Parent state: log, account, storage, deletes
                    state.log(address: addr1, topics: [], data: [0x01])
                    state.accounts[addr1] = StateAccount(basic: BasicAccount(balance: U256(from: 100), nonce: 1), code: nil, reset: false)
                    state.setStorage(address: addr1, key: key1, value: val1)
                    state.setDeleted(address: addr1)

                    state.enter(isStatic: false)

                    // Substate work that must be discarded on revert
                    state.log(address: addr2, topics: [], data: [0x02])
                    state.accounts[addr2] = StateAccount(basic: BasicAccount(balance: U256(from: 999), nonce: 0), code: nil, reset: false)
                    state.setStorage(address: addr2, key: key1, value: val2)
                    state.setCreated(address: addr2)

                    state.exitRevert()

                    expect(state.parent).to(beNil())
                    // Substate work fully discarded
                    expect(state.logs.count).to(equal(1))
                    expect(state.logs.first?.address).to(equal(addr1))
                    expect(state.accounts[addr2]).to(beNil())
                    expect(state.storages[addr2]).to(beNil())
                    expect(state.creates.contains(addr2)).to(beFalse())
                    // Parent state preserved
                    expect(state.accounts[addr1]?.basic.balance).to(equal(U256(from: 100)))
                    expect(state.storages[addr1]?[key1]).to(equal(val1))
                    expect(state.deletes).to(contain(addr1))
                }

                it("exitCommit on root substate triggers fatalError") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)
                    expect(state.parent).to(beNil())
                    expect(captureStandardError {
                        expect { state.exitCommit() }.to(throwAssertion())
                    }).to(contain("Cannot commit on root substate"))
                }

                it("exitRevert on root substate triggers fatalError") {
                    let backend = MockBackend()
                    let state = MemoryState(backend: backend, hardFork: .Berlin)
                    expect(state.parent).to(beNil())
                    expect(captureStandardError {
                        expect { state.exitRevert() }.to(throwAssertion())
                    }).to(contain("Cannot revert on root substate"))
                }
            }
        }
    }
}
