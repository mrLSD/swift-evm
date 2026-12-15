@testable import Interpreter
import Nimble
import PrimitiveTypes
import Quick

final class ExecutorSpec: QuickSpec {
    override class func spec() {
        describe("Executor") {
            context("authorityCode") {
                let a = H160(from: [UInt8](repeating: 0x11, count: 20))
                let b = H160(l0: 0x0011223344556677, l1: 0x8899aabbccddeeff, l2: 0x10325476)
                let c = H160(from: [UInt8](repeating: 0x33, count: 20))
                let marker: [UInt8] = [
                    0xef, 0x01, 0x00,
                    0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77,
                    0x88, 0x99, 0xaa, 0xbb, 0xcc, 0xdd, 0xee, 0xff,
                    0x10, 0x32, 0x54, 0x76,
                ]

                it("returns the designation unchanged before Prague without caching or warming its target") {
                    let forks = HardFork.allCases.prefix(while: { $0 != .Prague })
                    expect(forks.last).to(equal(.Cancun))
                    for fork in forks {
                        let backend = MockBackend()
                        backend.codes[a] = marker
                        backend.codes[b] = [0x00]
                        let state = MemoryState(gasLimit: 1000, backend: backend, hardFork: fork)
                        let before = state.metadata
                        let executor = Executor(state: state)

                        expect(executor.authorityCode(codeAddress: a)).to(equal(marker))
                        expect(backend.codeRequests).to(equal([a]))
                        expect(state.metadata).to(equal(before))
                        expect(state.accounts).to(beEmpty())
                        expect(backend.basicRequests).to(beEmpty())
                        expect(backend.existsRequests).to(beEmpty())
                    }
                }

                it("resolves exactly one level from Prague and warms only the delegate") {
                    let forks = HardFork.allCases.drop(while: { $0 != .Prague })
                    expect(forks.first).to(equal(.Prague))
                    let cases: [(code: [UInt8], targetCode: [UInt8], expected: [UInt8], requests: [H160], warm: [H160])] = [
                        ([0x60, 0x01], [], [0x60, 0x01], [a], []),
                        ([], [], [], [a], []),
                        (marker, [0x60, 0x02], [0x60, 0x02], [a, b], [b]),
                        (marker, [0xef, 0x01, 0x00] + c.BYTES, [0xef, 0x01, 0x00] + c.BYTES, [a, b], [b]),
                        ([0xef, 0x01, 0x00] + a.BYTES, [], [0xef, 0x01, 0x00] + a.BYTES, [a], [a]),
                        (marker, [], [], [a, b], [b]),
                        (Array(marker.dropLast()), [], Array(marker.dropLast()), [a], []),
                        (marker + [0], [], marker + [0], [a], []),
                        ([0xef, 0x00, 0x00] + b.BYTES, [], [0xef, 0x00, 0x00] + b.BYTES, [a], []),
                        ([0xef, 0x02, 0x00] + b.BYTES, [], [0xef, 0x02, 0x00] + b.BYTES, [a], []),
                        ([0xef, 0x01, 0x01] + b.BYTES, [], [0xef, 0x01, 0x01] + b.BYTES, [a], []),
                    ]
                    for fork in forks {
                        for (index, item) in cases.enumerated() {
                            let backend = MockBackend()
                            backend.codes[a] = item.code
                            if !item.targetCode.isEmpty {
                                backend.codes[b] = item.targetCode
                            }
                            let state = MemoryState(gasLimit: 1000, backend: backend, hardFork: fork)
                            let before = state.metadata
                            let executor = Executor(state: state)
                            let detail = "fork \(fork), case \(index)"
                            backend.onCodeRead = { [weak state] address in
                                if address == b {
                                    expect(state?.isCold(b)).to(beFalse(), description: detail)
                                }
                            }

                            expect(executor.authorityCode(codeAddress: a)).to(equal(item.expected), description: detail)
                            expect(backend.codeRequests).to(equal(item.requests), description: detail)
                            expect(state.metadata.accessedData()?.addresses).to(equal(Set(item.warm)), description: detail)
                            expect(state.metadata.gasometer).to(equal(before.gasometer))
                            expect(state.metadata.depth).to(beNil())
                            expect(state.accounts).to(beEmpty())
                            expect(state.logs).to(beEmpty())
                            expect(state.parent).to(beNil())
                            expect(backend.basicRequests).to(beEmpty())
                            expect(backend.existsRequests).to(beEmpty())
                            expect(backend.codeHashRequests).to(beEmpty())
                            expect(backend.hasCodeRequests).to(beEmpty())
                        }
                    }
                }

                it("uses local code and preserves an already warm delegate") {
                    for fork in HardFork.allCases.drop(while: { $0 != .Prague }) {
                        for localAddress in [a, b] {
                            for localCode: [UInt8] in [[], [0x60, 0x07]] {
                                let backend = MockBackend()
                                backend.codes[a] = marker
                                backend.codes[b] = [0xfe]
                                let state = MemoryState(gasLimit: 1000, backend: backend, hardFork: fork)
                                state.setCode(address: localAddress, code: localCode)
                                state.metadata.accessAddress(b)
                                backend.basicRequests = []
                                let accounts = state.accounts
                                let gas = state.metadata.gasometer
                                let executor = Executor(state: state)

                                expect(executor.authorityCode(codeAddress: a)).to(equal(localCode))
                                expect(backend.codeRequests).to(equal(localAddress == a ? [] : [a]))
                                expect(state.metadata.accessedData()?.addresses).to(equal(Set([b])))
                                expect(state.accounts).to(equal(accounts))
                                expect(state.metadata.gasometer).to(equal(gas))
                                expect(backend.basicRequests).to(beEmpty())
                                expect(backend.existsRequests).to(beEmpty())
                                expect(backend.codeHashRequests).to(beEmpty())
                                expect(backend.hasCodeRequests).to(beEmpty())
                            }
                        }
                    }
                }

                context("after replacing a cached designation") {
                    let newMarker: [UInt8] = [0xef, 0x01, 0x00] + c.BYTES
                    let replacements: [(name: String, code: [UInt8], target: H160?, result: [UInt8])] = [
                        ("another delegate", newMarker, c, [0x60, 0x0c]),
                        ("ordinary code", [0x60, 0x0a], nil, [0x60, 0x0a]),
                        ("empty code", [], nil, []),
                    ]
                    let exits: [(name: String, apply: @Sendable (MemoryState) -> Void, commits: Bool)] = [
                        ("commit", { $0.exitCommit() }, true),
                        ("revert", { $0.exitRevert() }, false),
                        ("discard", { $0.exitDiscard() }, false),
                    ]

                    func expectResolution(_ executor: Executor, code: [UInt8], target: H160?) {
                        let state = executor.state
                        expect(executor.authorityCode(codeAddress: a)).to(equal(code))
                        if let target {
                            expect(state.getAuthorityTarget(authority: a)).to(equal(target))
                            expect(state.metadata.accessedData()?.addresses).to(equal(Set([target])))
                        } else {
                            expect(state.getAuthorityTarget(authority: a)).to(beNil())
                            expect(state.metadata.accessedData()?.addresses).to(beEmpty())
                        }
                    }

                    for replacement in replacements {
                        it("uses \(replacement.name) after a write in the root") {
                            for fork in HardFork.allCases.drop(while: { $0 != .Prague }) {
                                let backend = MockBackend()
                                backend.codes = [a: marker, b: [0x60, 0x0b], c: [0x60, 0x0c]]
                                let state = MemoryState(gasLimit: 1000, backend: backend, hardFork: fork)
                                let executor = Executor(state: state)

                                expect(state.getAuthorityTarget(authority: a)).to(equal(b))
                                state.setCode(address: a, code: replacement.code)
                                expectResolution(executor, code: replacement.result, target: replacement.target)
                                expect(backend.codeRequests).to(equal(replacement.target == nil ? [a] : [a, c]))
                                expect(backend.existsRequests).to(beEmpty())
                            }
                        }

                        for exit in exits {
                            it("isolates \(replacement.name) in the child and resolves the parent after \(exit.name)") {
                                for fork in HardFork.allCases.drop(while: { $0 != .Prague }) {
                                    let backend = MockBackend()
                                    backend.codes = [a: marker, b: [0x60, 0x0b], c: [0x60, 0x0c]]
                                    let state = MemoryState(gasLimit: 1000, backend: backend, hardFork: fork)
                                    let executor = Executor(state: state)

                                    expect(state.getAuthorityTarget(authority: a)).to(equal(b))
                                    state.enter(gasLimit: 0, isStatic: false)
                                    state.setCode(address: a, code: replacement.code)
                                    expectResolution(executor, code: replacement.result, target: replacement.target)
                                    expect(state.parent?.code(address: a)).to(equal(marker))
                                    expect(state.parent?.getAuthorityTargetRecursive(authority: a)).to(equal(b))
                                    expect(state.parent?.metadata.accessedData()?.addresses).to(beEmpty())
                                    let childReads = replacement.target == nil ? [a] : [a, c]
                                    expect(backend.codeRequests).to(equal(childReads))

                                    exit.apply(state)
                                    if exit.commits {
                                        expect(state.code(address: a)).to(equal(replacement.code))
                                        if let target = replacement.target {
                                            expect(state.metadata.accessedData()?.addresses).to(equal(Set([target])))
                                        }
                                        expectResolution(executor, code: replacement.result, target: replacement.target)
                                        expect(backend.codeRequests).to(equal(childReads))
                                    } else {
                                        expect(state.code(address: a)).to(equal(marker))
                                        expect(state.metadata.accessedData()?.addresses).to(beEmpty())
                                        expectResolution(executor, code: [0x60, 0x0b], target: b)
                                        expect(backend.codeRequests).to(equal(childReads + [b]))
                                    }
                                    expect(backend.existsRequests).to(beEmpty())
                                }
                            }
                        }
                    }
                }
            }

            context("recordCreateTransactionCost") {
                it("charges initcode and every access-list entry at the fork's prices before warming") {
                    let forks = HardFork.allCases
                    // One zero and 32 nonzero bytes cost 2180 before Istanbul and 516 after it.
                    // Two identical entries cost 8600 from Berlin. Shanghai adds 4 gas for two initcode words.
                    let initCode = [UInt8(0)] + [UInt8](repeating: 1, count: 32)
                    let entry = AccessListItem(address: H160(from: [UInt8](repeating: 0x11, count: 20)), storageKeys: [.ZERO])
                    let list = [entry, entry]
                    let eras: [([HardFork], UInt64, UInt64)] = [
                        ([.Frontier], 23180, 0),
                        (Array(forks.drop(while: { $0 != .Homestead }).prefix(while: { $0 != .Istanbul })), 55180, 0),
                        ([.Istanbul], 53516, 0),
                        (Array(forks.drop(while: { $0 != .Berlin }).prefix(while: { $0 != .Shanghai })), 62116, 0),
                        (Array(forks.drop(while: { $0 != .Shanghai }).prefix(while: { $0 != .Prague })), 62120, 0),
                        (Array(forks.drop(while: { $0 != .Prague })), 62120, 22290),
                    ]
                    expect(eras.flatMap { $0.0 }).to(equal(forks))
                    expect(eras[1].0.first).to(equal(.Homestead))
                    expect(eras[1].0.last).to(equal(.Constantinople))
                    expect(eras[3].0.first).to(equal(.Berlin))
                    expect(eras[3].0.last).to(equal(.Paris))
                    expect(eras[4].0.first).to(equal(.Shanghai))
                    expect(eras[4].0.last).to(equal(.Cancun))
                    expect(eras[5].0.first).to(equal(.Prague))

                    for (group, intrinsic, floor) in eras {
                        for fork in group {
                            let detail = "fork \(fork)"
                            let short = MemoryState(gasLimit: intrinsic - 1, backend: MockBackend(), hardFork: fork)
                            let before = short.metadata
                            let rejected = Executor(state: short).recordCreateTransactionCost(initCode: initCode, accessList: list)
                            expect(rejected).to(beFailure(equal(.OutOfGas)), description: detail)
                            expect(short.metadata).to(equal(before), description: detail)

                            let state = MemoryState(gasLimit: intrinsic, backend: MockBackend(), hardFork: fork)
                            let executor = Executor(state: state)
                            let charge = executor.recordCreateTransactionCost(initCode: initCode, accessList: list)
                            expect(charge).to(beSuccess(), description: detail)
                            expect(state.metadata.gasometer.remaining).to(equal(0), description: detail)
                            expect(state.metadata.gasometer.floorGas).to(equal(floor), description: detail)
                            expect(executor.usedGas()).to(equal(intrinsic), description: detail)
                            expect(state.isCold(entry.address)).to(beTrue(), description: detail)
                            expect(state.isStorageCold(address: entry.address, key: .ZERO)).to(beTrue(), description: detail)
                            expect(state.accounts).to(beEmpty(), description: detail)
                            expect(state.parent).to(beNil(), description: detail)
                        }
                    }
                }

                it("checks the creation floor against the limit and leaves the difference available for execution") {
                    let forks = HardFork.allCases.drop(while: { $0 != .Prague })
                    expect(forks.first).to(equal(.Prague))
                    // 1337 nonzero bytes cost 53000 + 21392 + 84 = 74476. The floor is 21000 + 53480.
                    let initCode = [UInt8](repeating: 0xff, count: 1337)
                    for fork in forks {
                        let detail = "fork \(fork)"
                        let short = MemoryState(gasLimit: 74479, backend: MockBackend(), hardFork: fork)
                        let before = short.metadata
                        let rejected = Executor(state: short).recordCreateTransactionCost(initCode: initCode, accessList: [])
                        expect(rejected).to(beFailure(equal(.OutOfGas)), description: detail)
                        expect(short.metadata).to(equal(before), description: detail)

                        let state = MemoryState(gasLimit: 74480, backend: MockBackend(), hardFork: fork)
                        let executor = Executor(state: state)
                        let charge = executor.recordCreateTransactionCost(initCode: initCode, accessList: [])
                        expect(charge).to(beSuccess(), description: detail)
                        expect(state.metadata.gasometer.remaining).to(equal(4), description: detail)
                        expect(state.metadata.gasometer.floorGas).to(equal(74480), description: detail)
                        expect(executor.usedGas()).to(equal(74480), description: detail)
                    }
                }
            }

            context("usedGas") {
                it("keeps the transaction floor in the parent when a child returns its unused gas") {
                    let forks = HardFork.allCases.drop(while: { $0 != .Prague })
                    expect(forks.first).to(equal(.Prague))

                    let cost = GasCost.callTransactionCost(data: [0], accessList: [], authorizationCount: 0)
                    for fork in forks {
                        let detail = "fork \(fork)"
                        let state = MemoryState(gasLimit: 30000, backend: MockBackend(), hardFork: fork)
                        let executor = Executor(state: state)
                        let charge = state.metadata.recordTransaction(cost: cost)
                        expect(charge).to(beSuccess(), description: detail)

                        let budget = state.metadata.calcGasLimitAndRecord(targetGas: 30000)
                        expect(budget).to(equal(8996), description: detail)

                        state.enter(gasLimit: budget, isStatic: false)
                        expect(state.metadata.gasometer.floorGas).to(equal(0), description: detail)

                        state.exitCommit()
                        expect(state.metadata.gasometer.remaining).to(equal(8996), description: detail)
                        expect(state.metadata.gasometer.floorGas).to(equal(21010), description: detail)
                        expect(executor.usedGas()).to(equal(21010), description: detail)
                    }
                }

                it("applies the London refund cap and the Prague floor without consuming the refund") {
                    let beforeLondon = HardFork.allCases.prefix(while: { $0 != .London })
                    let fromLondon = HardFork.allCases.drop(while: { $0 != .London })
                    let untilPrague = fromLondon.prefix(while: { $0 != .Prague })
                    let fromPrague = fromLondon.drop(while: { $0 != .Prague })

                    expect(beforeLondon.last).to(equal(.Berlin))
                    expect(untilPrague.first).to(equal(.London))
                    expect(untilPrague.last).to(equal(.Cancun))
                    expect(fromPrague.first).to(equal(.Prague))

                    let cost = GasCost.callTransactionCost(data: [], accessList: [], authorizationCount: 0)
                    // The 21000 charge allows a refund of 10500 before London and 4200 from London.
                    // From Prague an empty call's floor covers the entire 21000.
                    let cases: [(ArraySlice<HardFork>, UInt64)] = [(beforeLondon, 10500), (untilPrague, 16800), (fromPrague, 21000)]

                    for (forks, expected) in cases {
                        for fork in forks {
                            let detail = "fork \(fork)"
                            var gas = Gas(limit: 100000)
                            gas.recordRefund(refund: 50000)
                            let state = MemoryState(metadata: .init(gasometer: gas, hardFork: fork), backend: MockBackend())
                            let executor = Executor(state: state)
                            let charge = state.metadata.recordTransaction(cost: cost)
                            expect(charge).to(beSuccess(), description: detail)

                            let before = state.metadata
                            expect(executor.usedGas()).to(equal(expected), description: detail)
                            expect(state.metadata).to(equal(before), description: detail)
                        }
                    }
                }

                it("uses the creation floor only when the refund takes the charge below it") {
                    let forks = HardFork.allCases.drop(while: { $0 != .Prague })
                    expect(forks.first).to(equal(.Prague))

                    // 1000 nonzero bytes cost 69064 including 32 initcode words. The floor is 61000.
                    let initCode = [UInt8](repeating: 1, count: 1000)
                    let cases: [(refund: Int64, payable: UInt64)] = [(-1, 69064), (8063, 61001), (8064, 61000), (8065, 61000)]

                    for fork in forks {
                        for item in cases {
                            let detail = "fork \(fork), refund \(item.refund)"
                            var gas = Gas(limit: 100000)
                            gas.recordRefund(refund: item.refund)
                            let state = MemoryState(metadata: .init(gasometer: gas, hardFork: fork), backend: MockBackend())
                            let executor = Executor(state: state)
                            let charge = executor.recordCreateTransactionCost(initCode: initCode, accessList: [])
                            expect(charge).to(beSuccess(), description: detail)
                            expect(executor.usedGas()).to(equal(item.payable), description: detail)
                            expect(state.metadata.gasometer.refunded).to(equal(item.refund), description: detail)
                            expect(state.metadata.gasometer.remaining).to(equal(30936), description: detail)
                        }
                    }
                }
            }

            context("callInner") {
                let caller = H160(from: [UInt8](repeating: 0x11, count: 20))
                let address = H160(from: [UInt8](repeating: 0x22, count: 20))
                let delegate = H160(from: [UInt8](repeating: 0x33, count: 20))
                let input: [UInt8] = [0xaa, 0x00, 0xbb]
                let marker: [UInt8] = [0xef, 0x01, 0x00] + delegate.BYTES

                // Starting below the gas limit exposes a double return on rollback, and a nonzero refund makes a reset visible.
                func makeExecutor(_ fork: HardFork, backend: MockBackend, remainingGas: UInt64 = 100) -> Executor {
                    var gas = Gas(limit: remainingGas + 21000)
                    _ = gas.recordCost(cost: 21000)
                    gas.recordRefund(refund: 19)
                    let state = MemoryState(metadata: .init(gasometer: gas, hardFork: fork), backend: backend)
                    return Executor(state: state, memoryLimit: 1 << 16)
                }

                func call(
                    _ executor: Executor, to target: H160, value: UInt64, gas: UInt64 = 40
                ) -> Capture<(reason: Machine.ExitReason, output: [UInt8]), Executor.TaggedRuntime> {
                    let transfer = Transfer(source: caller, target: target, value: U256(from: value))
                    let context = Machine.Context(targetAddress: target, callerAddress: caller, callValue: U256(from: value))
                    return executor.callInner(codeAddress: target, transfer: transfer, input: input, targetGas: gas, context: context)
                }

                it("runs SLOAD with exactly the gas left after charging the call transaction on every hard fork") {
                    let key = H256(from: U256(from: 7))
                    let list = [AccessListItem(address: address, storageKeys: [key])]
                    let forks = HardFork.allCases
                    // Columns: forks, gas limit, frame budget and calldata floor. Each limit is the base 21000,
                    // the calldata, the list from Berlin, PUSH1 at 3 and SLOAD. Calldata costs 140 before Istanbul
                    // and 36 from it. SLOAD costs 50, 200 from Tangerine and 800 on Istanbul. From Berlin the list
                    // costs 4300 and leaves the slot warm at 100. Before Berlin the list is not charged.
                    let eras: [([HardFork], UInt64, UInt64, UInt64)] = [
                        (Array(forks.prefix(while: { $0 != .Tangerine })), 21193, 53, 0),
                        (Array(forks.drop(while: { $0 != .Tangerine }).prefix(while: { $0 != .Istanbul })), 21343, 203, 0),
                        ([.Istanbul], 21839, 803, 0),
                        (Array(forks.drop(while: { $0 != .Berlin }).prefix(while: { $0 != .Prague })), 25439, 103, 0),
                        (Array(forks.drop(while: { $0 != .Prague })), 25439, 103, 21090),
                    ]

                    expect(eras.flatMap { $0.0 }).to(equal(forks))
                    expect(eras[0].0.last).to(equal(.Homestead))
                    expect(eras[1].0.last).to(equal(.Constantinople))
                    expect(eras[3].0.last).to(equal(.Cancun))

                    let cost = GasCost.callTransactionCost(data: input, accessList: list, authorizationCount: 0)
                    for (group, limit, budget, floor) in eras {
                        for fork in group {
                            let detail = "fork \(fork)"
                            let backend = MockBackend()
                            backend.codes[address] = [Opcode.PUSH1.rawValue, 7, Opcode.SLOAD.rawValue]
                            backend.storages[address] = [key: .MAX]

                            let state = MemoryState(gasLimit: limit, backend: backend, hardFork: fork)
                            let executor = Executor(state: state)
                            let charge = state.metadata.recordTransaction(cost: cost)
                            expect(charge).to(beSuccess(), description: detail)
                            expect(state.metadata.gasometer.floorGas).to(equal(floor), description: detail)
                            executor.warmAddressesAndStorage(caller: caller, address: address, accessList: list)

                            guard case .Trap(let frame) = call(executor, to: address, value: 0, gas: limit) else {
                                fail("Expected a prepared frame on \(fork)")
                                continue
                            }
                            let machine = frame.inner.machine
                            expect(machine.gas.remaining).to(equal(budget), description: detail)
                            expect(state.parent?.metadata.gasometer.remaining).to(equal(0), description: detail)

                            machine.evalLoop()

                            expect(machine.machineStatus).to(equal(.Exit(.Success(.Stop))), description: detail)
                            expect(machine.stack.data).to(equal([.MAX]), description: detail)
                            expect(machine.gas.remaining).to(equal(0), description: detail)
                            state.exitDiscard()
                            expect(state.metadata.gasometer.floorGas).to(equal(floor), description: detail)
                            expect(executor.usedGas()).to(equal(limit), description: detail)
                        }
                    }
                }

                it("requires the limit to cover the calldata floor but takes only the intrinsic gas from the budget") {
                    let forks = HardFork.allCases.drop(while: { $0 != .Prague })
                    expect(forks.first).to(equal(.Prague))
                    let cost = GasCost.callTransactionCost(data: input, accessList: [], authorizationCount: 0)

                    // Calldata `aa 00 bb` costs 21036 and has a floor of 21090.
                    for fork in forks {
                        let detail = "fork \(fork)"
                        let short = MemoryState(gasLimit: 21089, backend: MockBackend(), hardFork: fork)
                        let rejected = short.metadata.recordTransaction(cost: cost)
                        expect(rejected).to(beFailure(equal(.OutOfGas)), description: detail)
                        expect(short.metadata.gasometer.remaining).to(equal(21089), description: detail)

                        let backend = MockBackend()
                        backend.codes[address] = [Opcode.STOP.rawValue]

                        let state = MemoryState(gasLimit: 21090, backend: backend, hardFork: fork)
                        let executor = Executor(state: state)
                        let charge = state.metadata.recordTransaction(cost: cost)
                        expect(charge).to(beSuccess(), description: detail)
                        expect(state.metadata.gasometer.floorGas).to(equal(21090), description: detail)
                        executor.warmAddressesAndStorage(caller: caller, address: address, accessList: [])

                        guard case .Trap(let frame) = call(executor, to: address, value: 0, gas: 21090) else {
                            fail("Expected a prepared frame on \(fork)")
                            continue
                        }
                        expect(frame.inner.machine.gas.remaining).to(equal(54), description: detail)
                        expect(state.parent?.metadata.gasometer.remaining).to(equal(0), description: detail)

                        expect(state.metadata.gasometer.floorGas).to(equal(0), description: detail)
                        expect(state.parent?.metadata.gasometer.floorGas).to(equal(21090), description: detail)
                        state.exitRevert()
                        expect(state.metadata.gasometer.floorGas).to(equal(21090), description: detail)
                        expect(executor.usedGas()).to(equal(21090), description: detail)
                        expect(state.metadata.gasometer.remaining).to(equal(54), description: detail)
                    }
                }

                it("charges every authorization and caps the first entry's refund only after execution") {
                    let forks = HardFork.allCases.drop(while: { $0 != .Prague })
                    expect(forks.first).to(equal(.Prague))
                    let entry = Authorization(authority: address, address: delegate, nonce: 0, isValid: true)
                    // The duplicate fails the nonce check. Only a nonempty authority earns the first refund.
                    // Base 21000 + calldata 36 + 25000 per entry leave 100 for execution.
                    // A single entry limits the refund to 46036 / 5 = 9207. Two allow the full 12500.
                    let cases: [(list: [Authorization], balance: U256, limit: UInt64, refund: Int64, payable: UInt64)] = [
                        ([entry, entry], .ZERO, 71136, 0, 71036),
                        ([entry, entry], U256(from: 1), 71136, 12500, 58536),
                        ([entry], U256(from: 1), 46136, 12500, 36829),
                    ]

                    for fork in forks {
                        for item in cases {
                            let detail = "fork \(fork), balance \(item.balance), entries \(item.list.count)"
                            let backend = MockBackend()
                            backend.accounts[address] = .init(balance: item.balance, nonce: 0)
                            backend.codes[delegate] = [Opcode.STOP.rawValue]

                            let state = MemoryState(gasLimit: item.limit, backend: backend, hardFork: fork)
                            let executor = Executor(state: state)
                            let cost = GasCost.callTransactionCost(data: input, accessList: [], authorizationCount: UInt64(item.list.count))
                            let charge = state.metadata.recordTransaction(cost: cost)
                            expect(charge).to(beSuccess(), description: detail)
                            expect(state.metadata.gasometer.floorGas).to(equal(21090), description: detail)

                            _ = state.incNonce(address: caller)
                            executor.warmAddressesAndStorage(caller: caller, address: address, accessList: [])
                            executor.authorizedAccounts(item.list)

                            expect(state.metadata.gasometer.refunded).to(equal(item.refund), description: detail)
                            expect(backend.existsRequests).to(beEmpty(), description: detail)

                            guard case .Trap(let frame) = call(executor, to: address, value: 0, gas: item.limit) else {
                                fail("Expected a delegated call frame on \(detail)")
                                continue
                            }

                            expect(frame.inner.machine.code).to(equal([Opcode.STOP.rawValue]), description: detail)
                            expect(frame.inner.machine.gas.remaining).to(equal(100), description: detail)
                            expect(state.metadata.gasometer.refunded).to(equal(0), description: detail)
                            expect(state.parent?.metadata.gasometer.refunded).to(equal(item.refund), description: detail)

                            state.exitRevert()
                            expect(state.metadata.gasometer.remaining).to(equal(100), description: detail)
                            expect(executor.usedGas()).to(equal(item.payable), description: detail)
                            expect(state.metadata.gasometer.refunded).to(equal(item.refund), description: detail)
                            expect(state.basic(address: address).nonce).to(equal(1), description: detail)
                            expect(state.code(address: address)).to(equal(marker), description: detail)
                        }
                    }
                }

                it("reserves the available gas, transfers value and leaves the prepared machine unstarted") {
                    let beforeBerlin = HardFork.allCases.prefix(while: { $0 != .Berlin })
                    expect(beforeBerlin.last).to(equal(.Istanbul))
                    for fork in HardFork.allCases {
                        let backend = MockBackend()
                        let source = BasicAccount(balance: U256(from: 10), nonce: 5)
                        let target = BasicAccount(balance: U256(from: 3), nonce: 2)
                        backend.accounts = [caller: source, address: target]
                        backend.codes[address] = [0xfe]

                        let executor = makeExecutor(fork, backend: backend, remainingGas: 79000)
                        let state = executor.state
                        state.metadata.accessAddress(address)
                        state.metadata.accessAddress(caller)
                        state.metadata.accessStorage(address: address, key: .MAX)

                        let before = state.metadata
                        let sentinel = backend.sender
                        state.touch(address: sentinel)

                        let accounts = state.accounts
                        state.setStorage(address: sentinel, key: .ZERO, value: .MAX)
                        state.setTStorage(address: sentinel, key: .MAX, value: .ZERO)

                        let log = Log(address: sentinel, topics: [.MAX], data: [1])
                        state.log(address: sentinel, topics: log.topics, data: log.data)
                        state.setDeleted(address: sentinel)
                        state.setCreated(address: caller)
                        backend.basicRequests = []
                        backend.onCodeRead = { [weak state] _ in
                            expect(state?.metadata.gasometer.remaining).to(equal(0))
                            expect(state?.parent).to(beNil())
                        }

                        guard case .Trap(let frame) = call(executor, to: address, value: 7, gas: 100000) else {
                            fail("Expected an open call frame on \(fork)")
                            continue
                        }
                        guard let parent = state.parent else {
                            fail("Expected a parent state for the open call frame on \(fork)")
                            continue
                        }

                        expect(backend.codeRequests).to(equal([address]))
                        expect(backend.basicRequests).to(equal([address, caller]))
                        expect(backend.codeHashRequests).to(beEmpty())
                        expect(backend.hasCodeRequests).to(beEmpty())
                        expect(frame.kind).to(equal(.Call(address)))

                        let machine = frame.inner.machine
                        expect(machine.handler as AnyObject === executor).to(beTrue())
                        expect(machine.hardFork).to(equal(fork), description: "fork \(fork)")
                        expect(machine.memory.limit).to(equal(1 << 16))
                        expect(machine.data).to(equal(input))
                        expect(machine.code).to(equal([0xfe]))
                        expect(machine.context.targetAddress).to(equal(address))
                        expect(machine.context.callerAddress).to(equal(caller))
                        expect(machine.context.callValue).to(equal(U256(from: 7)))
                        expect(machine.machineStatus).to(equal(.NotStarted))
                        expect(machine.pc).to(equal(0))
                        expect(machine.stack.data).to(beEmpty())
                        expect(machine.gas).to(equal(Gas(limit: 79000)))
                        expect(state.metadata.accessed?.storage ?? []).to(beEmpty())
                        expect(machine.handler.isCold(address: address, index: .MAX)).to(equal(beforeBerlin.contains(fork)), description: "fork \(fork)")
                        expect(state.metadata.gasometer).to(equal(Gas(limit: 79000)))
                        expect(state.metadata.depth).to(equal(0))
                        expect(state.metadata.isStatic).to(beFalse())
                        expect(state.accounts[caller]?.basic).to(equal(BasicAccount(balance: U256(from: 3), nonce: 5)))
                        expect(state.accounts[address]?.basic).to(equal(BasicAccount(balance: U256(from: 10), nonce: 2)))
                        expect(parent.parent).to(beNil())
                        expect(parent.basic(address: caller)).to(equal(source))
                        expect(parent.basic(address: address)).to(equal(target))
                        expect(parent.accounts).to(equal(accounts))
                        expect(parent.storages).to(equal([sentinel: [.ZERO: .MAX]]))
                        expect(parent.tstorages).to(equal([sentinel: [.MAX: .ZERO]]))
                        expect(parent.logs).to(equal([log]))
                        expect(parent.deletes).to(equal(Set([sentinel])))
                        expect(parent.creates).to(equal(Set([caller])))
                        expect(parent.metadata.accessed == before.accessed).to(beTrue())
                        expect(parent.metadata.gasometer.refunded).to(equal(19))
                        expect(parent.metadata.gasometer.remaining).to(equal(0))

                        state.exitRevert()
                        expect(state.metadata).to(equal(before))
                        expect(state.accounts).to(equal(accounts))
                        expect(state.basic(address: caller)).to(equal(source))
                        expect(state.basic(address: address)).to(equal(target))
                    }
                }

                it("reserves up to the requested gas and opens a frame even with a zero budget") {
                    let budgets: [(available: UInt64, requested: UInt64, parent: UInt64, child: UInt64)] = [
                        (100, 40, 60, 40),
                        (0, 100, 0, 0),
                    ]
                    for fork in HardFork.allCases {
                        for budget in budgets {
                            let backend = MockBackend()
                            backend.accounts[caller] = BasicAccount(balance: U256(from: 10), nonce: 0)
                            backend.accounts[address] = BasicAccount(balance: U256(from: 3), nonce: 0)
                            backend.codes[address] = [0xfe]

                            let executor = makeExecutor(fork, backend: backend, remainingGas: budget.available)
                            let state = executor.state
                            guard case .Trap(let frame) = call(executor, to: address, value: 4, gas: budget.requested) else {
                                fail("Expected a call frame with gas \(budget.child) on \(fork)")
                                continue
                            }

                            expect(state.parent?.metadata.gasometer.remaining).to(equal(budget.parent))
                            expect(state.metadata.gasometer.remaining).to(equal(budget.child))
                            expect(frame.inner.machine.gas.remaining).to(equal(budget.child))
                            expect(state.accounts[caller]?.basic.balance).to(equal(U256(from: 6)))
                            expect(state.accounts[address]?.basic.balance).to(equal(U256(from: 7)))

                            state.exitRevert()
                        }
                    }
                }

                it("reads and tags the code address, touches the context address and credits the transfer recipient") {
                    let codeAddress = H160.MAX
                    let recipient = H160.ZERO
                    for fork in HardFork.allCases {
                        let backend = MockBackend()
                        backend.codes[codeAddress] = [0x60, 0x42]
                        backend.accounts[caller] = BasicAccount(balance: U256(from: 10), nonce: 0)

                        let executor = makeExecutor(fork, backend: backend)
                        let transfer = Transfer(source: caller, target: recipient, value: U256(from: 4))
                        let context = Machine.Context(targetAddress: address, callerAddress: caller, callValue: U256(from: 4))
                        guard case .Trap(let frame) = executor.callInner(codeAddress: codeAddress, transfer: transfer, input: input,
                                                                         targetGas: 40, context: context)
                        else {
                            fail("Expected separate code, context and transfer addresses on \(fork)")
                            continue
                        }

                        expect(backend.codeRequests).to(equal([codeAddress]))
                        expect(backend.basicRequests).to(equal([address, caller, recipient]))
                        expect(frame.kind).to(equal(.Call(codeAddress)))
                        expect(frame.inner.machine.code).to(equal([0x60, 0x42]))
                        expect(frame.inner.machine.context.targetAddress).to(equal(address))
                        expect(executor.state.accounts[codeAddress]).to(beNil())
                        expect(executor.state.accounts[address]?.basic.balance).to(equal(.ZERO))
                        expect(executor.state.accounts[recipient]?.basic.balance).to(equal(U256(from: 4)))
                        executor.state.exitRevert()
                    }
                }

                it("opens a frame with empty code and touches both accounts on a zero-value transfer") {
                    for fork in HardFork.allCases {
                        let backend = MockBackend()
                        let executor = makeExecutor(fork, backend: backend)
                        let state = executor.state
                        guard case .Trap(let frame) = call(executor, to: address, value: 0) else {
                            fail("Expected an empty-code frame on \(fork)")
                            continue
                        }

                        expect(frame.inner.machine.code).to(beEmpty())
                        expect(state.accounts[address]?.basic).to(equal(.default))
                        expect(state.accounts[caller]?.basic).to(equal(.default))
                        expect(state.parent?.accounts).to(beEmpty())
                        state.exitRevert()
                        expect(state.accounts).to(beEmpty())
                    }
                }

                it("keeps a self-transfer balance and rejects a value above it") {
                    for fork in HardFork.allCases {
                        for balance: UInt64 in [10, 3] {
                            let backend = MockBackend()
                            let source = BasicAccount(balance: U256(from: balance), nonce: 2)
                            backend.accounts[caller] = source

                            let executor = makeExecutor(fork, backend: backend)
                            let state = executor.state
                            switch (balance, call(executor, to: caller, value: 4)) {
                            case (10, .Trap):
                                expect(state.accounts[caller]?.basic).to(equal(source))
                                state.exitRevert()
                            case (3, .Exit(let exit)):
                                expect(exit.reason).to(equal(.Error(.OutOfFund)))
                                expect(exit.output).to(beEmpty())
                            default:
                                fail("Unexpected self-transfer result for balance \(balance) on \(fork)")
                            }

                            expect(state.parent).to(beNil())
                            expect(state.accounts).to(beEmpty())
                            expect(state.basic(address: caller)).to(equal(source))
                            expect(state.metadata.gasometer.remaining).to(equal(100))
                        }
                    }
                }

                it("checks depth after touching the target and before touching the sender") {
                    for fork in HardFork.allCases {
                        for depth: UInt in [1023, 1024] {
                            let backend = MockBackend()
                            backend.accounts[caller] = BasicAccount(balance: U256(from: 10), nonce: 0)

                            let executor = makeExecutor(fork, backend: backend)
                            let state = executor.state
                            let metadata = MemoryState.Metadata(gasometer: state.metadata.gasometer, isStatic: false, depth: depth, hardFork: fork)
                            state.metadata = metadata

                            switch (depth, call(executor, to: address, value: 4)) {
                            case (1023, .Trap):
                                expect(state.metadata.depth).to(equal(1024))
                                expect(state.parent?.metadata.depth).to(equal(1023))
                                state.exitRevert()
                            case (1024, .Exit(let exit)):
                                expect(exit.reason).to(equal(.Error(.CallTooDeep)))
                                expect(exit.output).to(beEmpty())
                                expect(backend.basicRequests).to(equal([address]))
                            default:
                                fail("Unexpected call result at parent depth \(depth) on \(fork)")
                            }

                            expect(state.metadata).to(equal(metadata))
                            expect(state.parent).to(beNil())
                            expect(state.accounts).to(beEmpty())
                            expect(state.basic(address: caller).balance).to(equal(U256(from: 10)))
                            expect(state.basic(address: address).balance).to(equal(.ZERO))
                        }
                    }
                }

                it("releases the caller-owned runtime and prepares a fresh child after each rollback") {
                    for fork in HardFork.allCases {
                        let backend = MockBackend()
                        backend.accounts[caller] = BasicAccount(balance: U256(from: 10), nonce: 1)
                        backend.accounts[address] = BasicAccount(balance: U256(from: 3), nonce: 2)
                        let executor = makeExecutor(fork, backend: backend)
                        let state = executor.state
                        let before = state.metadata
                        guard case .Exit(let exit) = call(executor, to: address, value: 11) else {
                            fail("Expected insufficient funds on \(fork)")
                            continue
                        }

                        expect(exit.reason).to(equal(.Error(.OutOfFund)))
                        expect(exit.output).to(beEmpty())
                        expect(backend.basicRequests).to(equal([address, caller]))
                        expect(state.metadata).to(equal(before))
                        expect(state.accounts).to(beEmpty())
                        expect(state.parent).to(beNil())
                        expect(state.basic(address: caller).balance).to(equal(U256(from: 10)))
                        expect(state.basic(address: address).balance).to(equal(U256(from: 3)))

                        for _ in 0 ..< 2 {
                            var frame: Executor.TaggedRuntime?
                            weak var probe: Runtime?
                            if case .Trap(let prepared) = call(executor, to: address, value: 4) {
                                frame = prepared
                            } else {
                                fail("Expected retry to prepare a frame on \(fork)")
                                break
                            }

                            expect(state.metadata.depth).to(equal(0))
                            expect(state.parent?.metadata.gasometer.remaining).to(equal(60))
                            expect(state.parent?.parent).to(beNil())
                            probe = frame?.inner
                            expect(probe).toNot(beNil())

                            expect(executor.isCold(address: caller, index: .MAX)).to(beTrue(), description: "fork \(fork)")
                            executor.warmTarget(address: caller, index: .MAX)
                            frame = nil

                            expect(probe).to(beNil())
                            expect(executor.state === state).to(beTrue())

                            state.exitRevert()
                            expect(state.metadata).to(equal(before))
                            expect(state.parent).to(beNil())
                        }
                    }
                }

                it("passes the original designation to the machine before Prague") {
                    let forks = HardFork.allCases.prefix(while: { $0 != .Prague })
                    expect(forks.last).to(equal(.Cancun))
                    for fork in forks {
                        let backend = MockBackend()
                        backend.codes = [address: marker, delegate: [0xfe]]
                        let executor = makeExecutor(fork, backend: backend)
                        guard case .Trap(let frame) = call(executor, to: address, value: 0) else {
                            fail("Expected the recipient's designation on \(fork)")
                            continue
                        }

                        expect(frame.inner.machine.code).to(equal(marker))
                        expect(backend.codeRequests).to(equal([address]))
                        expect(executor.state.isCold(delegate)).to(beTrue())

                        executor.state.exitRevert()
                    }
                }

                it("warms the delegate in the parent and transfers value only to the recipient from Prague") {
                    let forks = HardFork.allCases.drop(while: { $0 != .Prague })
                    expect(forks.first).to(equal(.Prague))

                    for fork in forks {
                        for value: UInt64 in [4, 11] {
                            let backend = MockBackend()
                            backend.accounts[caller] = BasicAccount(balance: U256(from: 10), nonce: 1)
                            backend.accounts[address] = BasicAccount(balance: U256(from: 3), nonce: 2)
                            backend.codes = [address: marker, delegate: [0x60, 0x42]]

                            let executor = makeExecutor(fork, backend: backend)
                            let state = executor.state
                            state.metadata.accessAddress(caller)
                            state.metadata.accessAddress(address)

                            switch (value, call(executor, to: address, value: value)) {
                            case (4, .Trap(let frame)):
                                expect(frame.kind).to(equal(.Call(address)))
                                expect(frame.inner.machine.code).to(equal([0x60, 0x42]))
                                expect(frame.inner.machine.context.targetAddress).to(equal(address))
                                expect(state.accounts[address]?.basic.balance).to(equal(U256(from: 7)))
                                expect(state.accounts[caller]?.basic.balance).to(equal(U256(from: 6)))
                                expect(state.accounts[delegate]).to(beNil())
                                expect(state.metadata.accessed?.addresses).to(beEmpty())
                                expect(state.parent?.isCold(delegate)).to(beFalse())
                                state.exitRevert()
                            case (11, .Exit(let exit)):
                                expect(exit.reason).to(equal(.Error(.OutOfFund)))
                                expect(exit.output).to(beEmpty())
                            default:
                                fail("Unexpected delegated call result for value \(value) on \(fork)")
                            }

                            expect(backend.codeRequests).to(equal([address, delegate]))
                            expect(backend.basicRequests).to(equal([address, caller]))
                            expect(backend.codeHashRequests).to(beEmpty())
                            expect(backend.hasCodeRequests).to(beEmpty())
                            expect(state.metadata.accessed?.addresses).to(equal(Set([caller, address, delegate])))
                            expect(state.metadata.gasometer.remaining).to(equal(100))
                            expect(state.parent).to(beNil())
                            expect(state.accounts).to(beEmpty())
                            expect(state.basic(address: caller).balance).to(equal(U256(from: 10)))
                            expect(state.basic(address: address).balance).to(equal(U256(from: 3)))
                        }
                    }
                }

                it("charges EXTCODEHASH 100 gas for the resolved delegate and 2600 for the same cold address in Prague") {
                    let code = [Opcode.EXTCODEHASH.rawValue]
                    let hash = try! H256.fromString(hex: "5f179612d7132c8ed24ba0e286d60d398c4aa1c234eb2274ca1bba47718e9d31").get()
                    let cases: [(recipientCode: [UInt8], cost: UInt64)] = [(marker, 100), (code, 2600)]
                    for item in cases {
                        let backend = MockBackend()
                        backend.codes = [address: item.recipientCode, delegate: code]
                        let executor = makeExecutor(.Prague, backend: backend, remainingGas: 2600)
                        guard case .Trap(let frame) = call(executor, to: address, value: 0, gas: 2600) else {
                            fail("Expected an open frame for recipient code \(item.recipientCode)")
                            continue
                        }

                        let machine = frame.inner.machine
                        expect(machine.code).to(equal(code))
                        expect(machine.context.targetAddress).to(equal(address))
                        expect(machine.stack.push(value: U256(from: H256(from: delegate)))).to(beSuccess())
                        machine.evalLoop()

                        expect(machine.machineStatus).to(equal(.Exit(.Success(.Stop))))
                        expect(machine.gas.remaining).to(equal(2600 - item.cost))
                        expect(machine.stack.data).to(equal([U256(from: hash)]))
                        expect(backend.codeHashRequests).to(equal([delegate]))
                        executor.state.exitRevert()
                    }
                }
            }

            context("transaction warming") {
                let caller = TestHandler.address1
                let target = TestHandler.address2
                let listed = TestHandler.address3
                let precompile = H160(from: [UInt8](repeating: 0, count: 19) + [1])
                let berlinOnward = HardFork.allCases.drop(while: { $0 != .Berlin })
                let beforeShanghai = berlinOnward.prefix(while: { $0 != .Shanghai })
                let fromShanghai = berlinOnward.drop(while: { $0 != .Shanghai })

                func accountReads(_ backend: MockBackend) -> [H160] {
                    backend.existsRequests + backend.basicRequests + backend.codeRequests + backend.codeHashRequests + backend.hasCodeRequests
                }

                it("leaves pre-Berlin state untouched even with a nonempty access list") {
                    let forks = HardFork.allCases.prefix(while: { $0 != .Berlin })
                    expect(forks.last).to(equal(.Istanbul))

                    for fork in forks {
                        let backend = MockBackend()
                        let state = MemoryState(gasLimit: 100, backend: backend, hardFork: fork)
                        let before = state.metadata
                        let accessList = [AccessListItem(address: listed, storageKeys: [.MAX])]
                        Executor(state: state).warmAddressesAndStorage(caller: caller, address: target, accessList: accessList)
                        let detail = "fork \(fork)"

                        expect(state.metadata).to(equal(before), description: detail)
                        expect(state.metadata.accessed).to(beNil(), description: detail)
                        expect(state.accounts).to(beEmpty(), description: detail)
                        expect(accountReads(backend)).to(beEmpty(), description: detail)
                        expect(backend.storageRequests).to(equal(0), description: detail)
                        expect(backend.coinbaseRequests).to(equal(0), description: detail)
                    }
                }

                it("warms the participants and listed slots from Berlin and adds coinbase from Shanghai") {
                    expect(beforeShanghai.first).to(equal(.Berlin))
                    expect(beforeShanghai.last).to(equal(.Paris))
                    expect(fromShanghai.first).to(equal(.Shanghai))

                    for (forks, warmsCoinbase) in [(beforeShanghai, false), (fromShanghai, true)] {
                        for fork in forks {
                            let backend = MockBackend()
                            var gas = Gas(limit: 100)
                            _ = gas.recordCost(cost: 20)
                            gas.recordRefund(refund: 5)
                            let state = MemoryState(metadata: .init(gasometer: gas, hardFork: fork), backend: backend)
                            let key = backend.storageKey1
                            let accessList: [AccessListItem] = [
                                .init(address: listed, storageKeys: [key, key]),
                                .init(address: backend.sender, storageKeys: []),
                                .init(address: listed, storageKeys: [.MAX]),
                                .init(address: target, storageKeys: [.ZERO]),
                                .init(address: caller, storageKeys: [key, .ZERO, .MAX]),
                            ]
                            Executor(state: state).warmAddressesAndStorage(caller: caller, address: target, accessList: accessList)
                            let detail = "fork \(fork)"

                            var addresses: Set<H160> = [caller, target, listed, backend.sender]
                            if warmsCoinbase {
                                addresses.insert(backend.coinBase)
                            }

                            expect(state.metadata.accessed?.addresses).to(equal(addresses), description: detail)
                            expect(state.isCold(backend.coinBase)).to(equal(!warmsCoinbase), description: detail)
                            expect(backend.coinbaseRequests).to(equal(warmsCoinbase ? 1 : 0), description: detail)

                            let slots: Set<MemoryState.Storage> = [
                                .init(address: listed, index: key), .init(address: listed, index: .MAX), .init(address: target, index: .ZERO),
                                .init(address: caller, index: key), .init(address: caller, index: .ZERO), .init(address: caller, index: .MAX),
                            ]

                            expect(state.metadata.accessed?.storage).to(equal(slots), description: detail)
                            expect(state.isStorageCold(address: listed, key: .ZERO)).to(beTrue(), description: detail)
                            expect(state.metadata.gasometer).to(equal(gas), description: detail)
                            expect(state.accounts).to(beEmpty(), description: detail)
                            expect(accountReads(backend)).to(beEmpty(), description: detail)
                            expect(backend.storageRequests).to(equal(0), description: detail)
                        }
                    }
                }

                it("preserves existing warmth when caller, recipient and coinbase coincide") {
                    for (forks, coinbaseRequests) in [(beforeShanghai, 0), (fromShanghai, 1)] {
                        for fork in forks {
                            let backend = MockBackend()
                            let state = MemoryState(gasLimit: 0, backend: backend, hardFork: fork)
                            state.metadata.accessAddress(listed)
                            state.metadata.accessStorage(address: listed, key: .MAX)
                            Executor(state: state).warmAddressesAndStorage(caller: backend.coinBase, address: backend.coinBase, accessList: [])
                            let detail = "fork \(fork)"

                            expect(state.metadata.accessed?.addresses).to(equal(Set([listed, backend.coinBase])), description: detail)
                            expect(state.isStorageCold(address: listed, key: .MAX)).to(beFalse(), description: detail)
                            expect(backend.coinbaseRequests).to(equal(coinbaseRequests), description: detail)
                        }
                    }
                }

                it("records the entries in the current substate, so its revert drops them") {
                    for fork in berlinOnward {
                        let state = MemoryState(gasLimit: 0, backend: MockBackend(), hardFork: fork)
                        state.enter(gasLimit: 0, isStatic: false)
                        let accessList = [AccessListItem(address: listed, storageKeys: [.MAX])]
                        Executor(state: state).warmAddressesAndStorage(caller: caller, address: target, accessList: accessList)
                        let detail = "fork \(fork)"

                        expect(state.isCold(caller)).to(beFalse(), description: detail)
                        expect(state.isCold(target)).to(beFalse(), description: detail)
                        expect(state.isCold(listed)).to(beFalse(), description: detail)
                        expect(state.isStorageCold(address: listed, key: .MAX)).to(beFalse(), description: detail)

                        state.exitRevert()

                        expect(state.metadata.accessed?.addresses).to(beEmpty(), description: detail)
                        expect(state.metadata.accessed?.storage).to(beEmpty(), description: detail)
                    }
                }

                it("keeps the transaction's warm entries visible across a reverted child") {
                    for fork in berlinOnward {
                        let state = MemoryState(gasLimit: 0, backend: MockBackend(), hardFork: fork)
                        let accessList = [AccessListItem(address: listed, storageKeys: [.MAX])]
                        Executor(state: state).warmAddressesAndStorage(caller: caller, address: target, accessList: accessList)
                        let detail = "fork \(fork)"
                        state.enter(gasLimit: 0, isStatic: false)

                        expect(state.isCold(caller)).to(beFalse(), description: detail)
                        expect(state.isCold(target)).to(beFalse(), description: detail)
                        expect(state.isCold(listed)).to(beFalse(), description: detail)
                        expect(state.isStorageCold(address: listed, key: .MAX)).to(beFalse(), description: detail)

                        state.metadata.accessStorage(address: listed, key: .ZERO)
                        state.exitRevert()

                        expect(state.isCold(caller)).to(beFalse(), description: detail)
                        expect(state.isCold(target)).to(beFalse(), description: detail)
                        expect(state.isCold(listed)).to(beFalse(), description: detail)
                        expect(state.isStorageCold(address: listed, key: .MAX)).to(beFalse(), description: detail)
                        expect(state.isStorageCold(address: listed, key: .ZERO)).to(beTrue(), description: detail)
                    }
                }

                it("warms only the caller, the recipient and, from Shanghai, the coinbase when the access list is empty") {
                    for (forks, warmsCoinbase) in [(beforeShanghai, false), (fromShanghai, true)] {
                        for fork in forks {
                            let backend = MockBackend()
                            let state = MemoryState(gasLimit: 0, backend: backend, hardFork: fork)
                            Executor(state: state).warmAddressesAndStorage(caller: caller, address: target, accessList: [])
                            let detail = "fork \(fork)"
                            let addresses: Set<H160> = warmsCoinbase ? [caller, target, backend.coinBase] : [caller, target]

                            expect(state.metadata.accessed?.addresses).to(equal(addresses), description: detail)
                            expect(state.metadata.accessed?.storage).to(beEmpty(), description: detail)
                        }
                    }
                }

                it("prices BALANCE of the caller, the recipient and a listed address as warm and of another address as cold") {
                    let unlisted = H160(from: [UInt8](repeating: 0x77, count: 20))

                    for fork in berlinOnward {
                        let state = MemoryState(gasLimit: 3000, backend: MockBackend(), hardFork: fork)
                        let executor = Executor(state: state)
                        executor.warmAddressesAndStorage(caller: caller, address: target, accessList: [.init(address: listed, storageKeys: [])])
                        let m = Machine(data: [], code: [UInt8](repeating: Opcode.BALANCE.rawValue, count: 4), gasLimit: 3000, memoryLimit: 0,
                                        context: TestMachine.defaultContext(), handler: executor, hardFork: fork)
                        let steps: [(address: H160, remaining: UInt64)] = [(caller, 2900), (target, 2800), (listed, 2700), (unlisted, 100)]

                        for step in steps {
                            let detail = "fork \(fork), address \(step.address)"
                            expect(m.stack.push(value: U256(from: H256(from: step.address)))).to(beSuccess(), description: detail)

                            m.step()

                            expect(m.machineStatus).to(equal(.Continue), description: detail)
                            expect(m.gas.remaining).to(equal(step.remaining), description: detail)
                        }
                    }
                }

                it("leaves an unlisted 0x01 cold when the transaction targets another address") {
                    for fork in berlinOnward {
                        let state = MemoryState(gasLimit: 0, backend: MockBackend(), hardFork: fork)
                        Executor(state: state).warmAddressesAndStorage(caller: caller, address: target, accessList: [])
                        expect(state.isCold(precompile)).to(beTrue(), description: "fork \(fork)")
                    }
                }

                it("warms 0x01 as the transaction recipient even with an empty access list") {
                    for fork in berlinOnward {
                        let state = MemoryState(gasLimit: 0, backend: MockBackend(), hardFork: fork)
                        Executor(state: state).warmAddressesAndStorage(caller: caller, address: precompile, accessList: [])
                        expect(state.isCold(precompile)).to(beFalse(), description: "fork \(fork)")
                    }
                }
            }

            context("authorization list") {
                let authority = TestHandler.address1
                let other = TestHandler.address2
                let delegateBytes: [UInt8] = Array(1 ... 20)
                let delegate = H160(from: delegateBytes)
                let marker: [UInt8] = [0xef, 0x01, 0x00] + delegateBytes
                let otherMarker: [UInt8] = [0xef, 0x01, 0x00] + other.BYTES
                let fromPrague = HardFork.allCases.drop(while: { $0 != .Prague })

                func expectNoEffect(_ list: [Authorization], on fork: HardFork) {
                    let backend = MockBackend()
                    backend.accounts[authority] = .default
                    var gas = Gas(limit: 100)
                    _ = gas.recordCost(cost: 20)
                    gas.recordRefund(refund: 5)
                    let state = MemoryState(metadata: .init(gasometer: gas, hardFork: fork), backend: backend)
                    state.metadata.accessAddress(other)
                    let before = state.metadata
                    let detail = "fork \(fork), entries \(list)"

                    Executor(state: state).authorizedAccounts(list)

                    expect(state.metadata).to(equal(before), description: detail)
                    expect(state.accounts).to(beEmpty(), description: detail)
                    expect(backend.basicRequests + backend.existsRequests + backend.codeRequests).to(beEmpty(), description: detail)
                    expect(backend.hasCodeRequests + backend.codeHashRequests).to(beEmpty(), description: detail)
                    expect(backend.storageRequests).to(equal(0), description: detail)
                    expect(backend.coinbaseRequests).to(equal(0), description: detail)
                }

                it("ignores valid authorizations before Prague without reading the backend") {
                    let forks = HardFork.allCases.prefix(while: { $0 != .Prague })
                    expect(forks.last).to(equal(.Cancun))
                    for fork in forks {
                        expectNoEffect([.init(authority: authority, address: delegate, nonce: 0, isValid: true)], on: fork)
                    }
                }

                it("skips invalid authorizations and the maximum nonce before reading or warming the authority") {
                    expect(fromPrague.first).to(equal(.Prague))
                    for fork in fromPrague {
                        expectNoEffect([], on: fork)
                        expectNoEffect([.init(authority: authority, address: delegate, nonce: 0, isValid: false)], on: fork)
                        expectNoEffect([.init(authority: authority, address: delegate, nonce: .max, isValid: true)], on: fork)
                    }
                }

                it("keeps a rejected account untouched and includes its authority in the final warm set") {
                    let cases: [(code: [UInt8], nonce: UInt64, basicReads: [H160])] = [
                        ([0x60, 0x01], 5, []),
                        ([0xef, 0x02, 0x00] + delegateBytes, 5, []),
                        (Array(marker.dropLast()), 5, []),
                        (marker + [0], 5, []),
                        ([], 4, [authority]),
                        ([], 6, [authority]),
                    ]
                    for fork in fromPrague {
                        for item in cases {
                            let detail = "fork \(fork), code \(item.code), nonce \(item.nonce)"
                            let backend = MockBackend()
                            backend.accounts[authority] = .init(balance: .ZERO, nonce: 5)
                            backend.codes[authority] = item.code
                            let state = MemoryState(gasLimit: 100, backend: backend, hardFork: fork)
                            let gas = state.metadata.gasometer

                            Executor(state: state).authorizedAccounts([.init(authority: authority, address: delegate,
                                                                             nonce: item.nonce, isValid: true)])

                            expect(state.metadata.accessed?.addresses).to(equal(Set([authority])), description: detail)
                            expect(state.metadata.accessed?.authority).to(beEmpty(), description: detail)
                            expect(state.metadata.gasometer).to(equal(gas), description: detail)
                            expect(state.accounts).to(beEmpty(), description: detail)
                            expect(backend.codeRequests).to(equal([authority]), description: detail)
                            expect(backend.basicRequests).to(equal(item.basicReads), description: detail)
                            expect(backend.existsRequests).to(beEmpty(), description: detail)
                            expect(backend.hasCodeRequests).to(beEmpty(), description: detail)
                            expect(backend.codeHashRequests).to(beEmpty(), description: detail)
                        }
                    }
                }

                let cases: [(name: String, account: BasicAccount?, nextNonce: UInt64, refund: Int64)] = [
                    ("absent", nil, 1, 0),
                    ("present and empty", .default, 1, 0),
                    ("funded with zero nonce", .init(balance: U256(from: 1), nonce: 0), 1, 12500),
                    ("nonempty by nonce alone", .init(balance: .ZERO, nonce: 1), 2, 12500),
                    ("funded", .init(balance: U256(from: 23), nonce: 5), 6, 12500),
                    ("at the last admissible nonce", .init(balance: .ZERO, nonce: UInt64.max - 1), .max, 12500),
                ]
                for item in cases {
                    it("delegates an authority that is \(item.name) and refunds \(item.refund) gas") {
                        for fork in fromPrague {
                            let backend = MockBackend()
                            backend.accounts[authority] = item.account
                            backend.codes[delegate] = [0x60, 0x2a]
                            let accounts = backend.accounts
                            let codes = backend.codes
                            let state = MemoryState(gasLimit: 100, backend: backend, hardFork: fork)
                            let executor = Executor(state: state)
                            executor.authorizedAccounts([.init(authority: authority, address: delegate,
                                                               nonce: item.account?.nonce ?? 0, isValid: true)])

                            let expected = BasicAccount(balance: item.account?.balance ?? .ZERO, nonce: item.nextNonce)
                            expect(state.accounts[authority]?.basic).to(equal(expected), description: "fork \(fork)")
                            expect(state.code(address: authority)).to(equal(marker), description: "fork \(fork)")
                            expect(state.metadata.accessed?.addresses).to(equal(Set([authority])), description: "fork \(fork)")
                            expect(state.metadata.accessed?.authority).to(equal([authority: delegate]), description: "fork \(fork)")
                            expect(state.metadata.gasometer.refunded).to(equal(item.refund), description: "fork \(fork)")
                            expect(state.metadata.gasometer.remaining).to(equal(100), description: "fork \(fork)")
                            expect(backend.existsRequests).to(beEmpty(), description: "fork \(fork)")
                            expect(backend.codeRequests).to(equal([authority]), description: "fork \(fork)")
                            // Step 8 reuses the balance and nonce read for the nonce check in step 6.
                            expect(backend.basicRequests).to(equal([authority]), description: "fork \(fork)")
                            expect(backend.hasCodeRequests).to(beEmpty(), description: "fork \(fork)")
                            expect(backend.codeHashRequests).to(beEmpty(), description: "fork \(fork)")
                            expect(backend.accounts).to(equal(accounts), description: "fork \(fork)")
                            expect(backend.codes).to(equal(codes), description: "fork \(fork)")

                            expect(executor.authorityCode(codeAddress: authority)).to(equal([0x60, 0x2a]), description: "fork \(fork)")
                            expect(backend.codeRequests).to(equal([authority, delegate]), description: "fork \(fork)")
                        }
                    }
                }

                it("clears a touched empty authority without refunding it") {
                    for fork in fromPrague {
                        let backend = MockBackend()
                        let state = MemoryState(gasLimit: 100, backend: backend, hardFork: fork)
                        state.touch(address: authority)
                        backend.basicRequests = []
                        Executor(state: state).authorizedAccounts([.init(authority: authority, address: .ZERO, nonce: 0, isValid: true)])

                        expect(state.metadata.gasometer.refunded).to(equal(0), description: "fork \(fork)")
                        expect(state.accounts[authority]?.code).to(equal([]), description: "fork \(fork)")
                        expect(state.accounts[authority]?.basic.nonce).to(equal(1), description: "fork \(fork)")
                        expect(state.metadata.accessed?.addresses).to(equal(Set([authority])), description: "fork \(fork)")
                        expect(state.metadata.accessed?.authority).to(beEmpty(), description: "fork \(fork)")
                        expect(backend.basicRequests).to(beEmpty(), description: "fork \(fork)")
                        expect(backend.existsRequests).to(beEmpty(), description: "fork \(fork)")
                    }
                }

                it("uses the authority's own code before clearing, including a local override") {
                    // Balance and nonce are zero. Only the visible designation qualifies for a refund.
                    let cases: [(stored: [UInt8], local: [UInt8]?, refund: Int64)] = [
                        (marker, nil, 12500),
                        (marker, [], 0),
                        ([], marker, 12500),
                        ([], nil, 0),
                    ]

                    for fork in fromPrague {
                        for item in cases {
                            let detail = "fork \(fork), stored \(item.stored), local \(String(describing: item.local))"
                            let backend = MockBackend()
                            backend.codes[authority] = item.stored
                            // Storage is outside the EIP-161 emptiness test.
                            backend.storages[authority] = [.ZERO: .MAX]
                            var gas = Gas(limit: 100)
                            gas.recordRefund(refund: 7)
                            let state = MemoryState(metadata: .init(gasometer: gas, hardFork: fork), backend: backend)
                            if let code = item.local {
                                state.setCode(address: authority, code: code)
                            }

                            Executor(state: state).authorizedAccounts([.init(authority: authority, address: .ZERO, nonce: 0, isValid: true)])

                            expect(state.metadata.gasometer.refunded).to(equal(7 + item.refund), description: detail)
                            expect(state.metadata.gasometer.remaining).to(equal(100), description: detail)
                            expect(state.accounts[authority]?.code).to(equal([]), description: detail)
                            expect(state.accounts[authority]?.basic.nonce).to(equal(1), description: detail)
                            expect(state.metadata.accessed?.authority).to(beEmpty(), description: detail)
                            expect(backend.basicRequests).to(equal([authority]), description: detail)
                            expect(backend.codeRequests).to(equal(item.local == nil ? [authority] : []), description: detail)
                            expect(backend.existsRequests + backend.hasCodeRequests + backend.codeHashRequests).to(beEmpty(), description: detail)
                            expect(backend.storageRequests).to(equal(0), description: detail)
                        }
                    }
                }

                it("uses the journal balance when it changes the authority's emptiness") {
                    let cases: [(stored: U256, local: U256, refund: Int64)] = [
                        (U256(from: 1), .ZERO, 0),
                        (.ZERO, U256(from: 1), 12500),
                    ]
                    for fork in fromPrague {
                        for item in cases {
                            let detail = "fork \(fork), stored \(item.stored), local \(item.local)"
                            let backend = MockBackend()
                            backend.accounts[authority] = .init(balance: item.stored, nonce: 0)

                            let state = MemoryState(gasLimit: 100, backend: backend, hardFork: fork)
                            state.resetBalance(address: authority)
                            state.deposit(address: authority, value: item.local)

                            Executor(state: state).authorizedAccounts([.init(authority: authority, address: delegate, nonce: 0, isValid: true)])

                            expect(state.metadata.gasometer.refunded).to(equal(item.refund), description: detail)
                            expect(state.accounts[authority]?.basic).to(equal(.init(balance: item.local, nonce: 1)), description: detail)
                            expect(state.accounts[authority]?.code).to(equal(marker), description: detail)
                            expect(backend.basicRequests).to(equal([authority]), description: detail)
                            expect(backend.existsRequests).to(beEmpty(), description: detail)
                        }
                    }
                }

                it("accepts the authority itself and a precompile address as delegation targets") {
                    let precompile = H160(from: [UInt8](repeating: 0, count: 19) + [1])
                    for fork in fromPrague {
                        for (role, target) in [("self", authority), ("precompile 0x01", precompile)] {
                            let detail = "fork \(fork), target \(role)"
                            let state = MemoryState(gasLimit: 100, backend: MockBackend(), hardFork: fork)

                            Executor(state: state).authorizedAccounts([.init(authority: authority, address: target, nonce: 0, isValid: true)])

                            expect(state.code(address: authority)).to(equal([0xef, 0x01, 0x00] + target.BYTES), description: detail)
                            expect(state.basic(address: authority).nonce).to(equal(1), description: detail)
                            expect(state.metadata.accessed?.authority).to(equal([authority: target]), description: detail)
                            expect(state.metadata.accessed?.addresses).to(equal(Set([authority])), description: detail)
                            expect(state.metadata.gasometer.refunded).to(equal(0), description: detail)
                        }
                    }
                }

                it("replaces an existing delegation with or without a cached target and clears it for the zero address") {
                    for fork in fromPrague {
                        for cached in [false, true] {
                            let detail = "fork \(fork), cached target \(cached)"
                            let backend = MockBackend()
                            backend.codes[authority] = otherMarker
                            let state = MemoryState(gasLimit: 100, backend: backend, hardFork: fork)
                            let executor = Executor(state: state)
                            if cached {
                                expect(state.getAuthorityTarget(authority: authority)).to(equal(other), description: detail)
                            }

                            executor.authorizedAccounts([.init(authority: authority, address: delegate, nonce: 0, isValid: true)])

                            expect(state.metadata.accessed?.authority).to(equal([authority: delegate]), description: detail)
                            expect(state.code(address: authority)).to(equal(marker), description: detail)
                            expect(state.accounts[authority]?.basic.nonce).to(equal(1), description: detail)
                            expect(state.metadata.gasometer.refunded).to(equal(12500), description: detail)

                            executor.authorizedAccounts([.init(authority: authority, address: .ZERO, nonce: 1, isValid: true)])

                            expect(state.metadata.accessed?.authority).to(beEmpty(), description: detail)
                            expect(state.accounts[authority]?.code).to(equal([]), description: detail)
                            expect(executor.authorityCode(codeAddress: authority)).to(equal([]), description: detail)
                            expect(state.accounts[authority]?.basic.nonce).to(equal(2), description: detail)
                            expect(state.metadata.gasometer.refunded).to(equal(25000), description: detail)
                            expect(backend.codeRequests).to(equal([authority]), description: detail)
                            expect(backend.basicRequests).to(equal([authority]), description: detail)
                            expect(backend.existsRequests).to(beEmpty(), description: detail)
                            expect(backend.hasCodeRequests + backend.codeHashRequests).to(beEmpty(), description: detail)
                        }
                    }
                }

                it("uses the nonce and code resulting from the preceding authorization") {
                    let repeats: [(nonce: UInt64, target: H160, code: [UInt8], nextNonce: UInt64, refund: Int64)] = [
                        (0, delegate, marker, 1, 0),
                        (1, other, otherMarker, 2, 12500),
                    ]
                    for fork in fromPrague {
                        for item in repeats {
                            let detail = "fork \(fork), repeated nonce \(item.nonce)"
                            let backend = MockBackend()
                            let state = MemoryState(gasLimit: 100, backend: backend, hardFork: fork)
                            Executor(state: state).authorizedAccounts([
                                .init(authority: authority, address: delegate, nonce: 0, isValid: true),
                                .init(authority: authority, address: other, nonce: item.nonce, isValid: true),
                            ])

                            expect(state.metadata.accessed?.authority).to(equal([authority: item.target]), description: detail)
                            expect(state.code(address: authority)).to(equal(item.code), description: detail)
                            expect(state.accounts[authority]?.basic.nonce).to(equal(item.nextNonce), description: detail)
                            expect(state.metadata.gasometer.refunded).to(equal(item.refund), description: detail)
                            expect(backend.existsRequests).to(beEmpty(), description: detail)
                            expect(backend.codeRequests).to(equal([authority]), description: detail)
                            expect(backend.basicRequests).to(equal([authority]), description: detail)
                        }
                    }
                }

                it("refunds only nonempty authorities in a list with empty and rejected entries") {
                    let empty = H160(from: [UInt8](repeating: 0x44, count: 20))
                    for fork in fromPrague {
                        let backend = MockBackend()
                        backend.accounts[authority] = .init(balance: U256(from: 1), nonce: 0)
                        backend.accounts[empty] = .default
                        backend.accounts[other] = .init(balance: .ZERO, nonce: 5)
                        let state = MemoryState(gasLimit: 100, backend: backend, hardFork: fork)
                        state.metadata.accessAddress(delegate)
                        backend.onCodeRead = { [weak state] address in
                            expect(state?.metadata.accessed?.addresses).to(equal(Set([delegate])),
                                                                           description: "fork \(fork), reading \(address)")
                        }
                        Executor(state: state).authorizedAccounts([
                            .init(authority: authority, address: delegate, nonce: 0, isValid: true),
                            .init(authority: other, address: delegate, nonce: 5, isValid: false),
                            .init(authority: other, address: delegate, nonce: .max, isValid: true),
                            .init(authority: empty, address: delegate, nonce: 0, isValid: true),
                            .init(authority: backend.sender, address: delegate, nonce: 10, isValid: true),
                            .init(authority: other, address: delegate, nonce: 4, isValid: true),
                            .init(authority: other, address: delegate, nonce: 5, isValid: true),
                        ])

                        expect(state.metadata.gasometer.refunded).to(equal(25000), description: "fork \(fork)")
                        expect(state.metadata.gasometer.remaining).to(equal(100), description: "fork \(fork)")
                        let warmed = Set([delegate, authority, empty, backend.sender, other])
                        let targets = [authority: delegate, empty: delegate, other: delegate]

                        expect(state.metadata.accessed?.addresses).to(equal(warmed), description: "fork \(fork)")
                        expect(state.metadata.accessed?.authority).to(equal(targets), description: "fork \(fork)")
                        expect(state.accounts[authority]?.basic.nonce).to(equal(1), description: "fork \(fork)")
                        expect(state.accounts[empty]?.basic.nonce).to(equal(1), description: "fork \(fork)")
                        expect(state.accounts[other]?.basic.nonce).to(equal(6), description: "fork \(fork)")
                        expect(backend.existsRequests).to(beEmpty(), description: "fork \(fork)")
                    }
                }

                it("creates an authority on clearing and refunds each subsequent authorization in the same list") {
                    for fork in fromPrague {
                        let backend = MockBackend()
                        let state = MemoryState(gasLimit: 100, backend: backend, hardFork: fork)
                        let executor = Executor(state: state)
                        let detail = "fork \(fork)"
                        executor.authorizedAccounts([.init(authority: authority, address: .ZERO, nonce: 0, isValid: true)])

                        expect(state.exists(address: authority)).to(beTrue(), description: detail)
                        expect(state.accounts[authority]?.code).to(equal([]), description: detail)
                        expect(state.basic(address: authority).nonce).to(equal(1), description: detail)
                        expect(state.metadata.accessed?.authority).to(beEmpty(), description: detail)
                        expect(state.metadata.gasometer.refunded).to(equal(0), description: detail)

                        executor.authorizedAccounts([
                            .init(authority: authority, address: delegate, nonce: 1, isValid: true),
                            .init(authority: authority, address: other, nonce: 2, isValid: true),
                        ])

                        expect(state.code(address: authority)).to(equal(otherMarker), description: detail)
                        expect(state.basic(address: authority).nonce).to(equal(3), description: detail)
                        expect(state.metadata.accessed?.authority).to(equal([authority: other]), description: detail)
                        expect(state.metadata.gasometer.refunded).to(equal(25000), description: detail)
                        expect(backend.basicRequests).to(equal([authority]), description: detail)
                        expect(backend.existsRequests).to(beEmpty(), description: detail)
                    }
                }
            }

            context("access journal") {
                let a = TestHandler.address1
                let b = TestHandler.address2

                func machine(_ executor: Executor, code: [UInt8], gas: UInt64, context: Machine.Context = TestMachine.defaultContext()) -> Machine {
                    Machine(data: [], code: code, gasLimit: gas, memoryLimit: 0, context: context,
                            handler: executor, hardFork: executor.hardFork)
                }

                it("keeps addresses and storage slots cold before Berlin") {
                    let forks = HardFork.allCases.prefix(while: { $0 != .Berlin })
                    expect(forks.last).to(equal(.Istanbul))
                    for fork in forks {
                        let state = MemoryState(gasLimit: 0, backend: MockBackend(), hardFork: fork)
                        let executor = Executor(state: state)
                        expect(executor.isCold(address: a)).to(beTrue(), description: "fork \(fork)")
                        executor.warmTarget(address: a)
                        expect(executor.isCold(address: a)).to(beTrue(), description: "fork \(fork)")
                        executor.warmTarget(address: a, index: .MAX)
                        expect(executor.isCold(address: a, index: .MAX)).to(beTrue(), description: "fork \(fork)")
                        expect(state.metadata.accessed).to(beNil(), description: "fork \(fork)")
                    }
                }

                let exits: [(name: String, apply: @Sendable (MemoryState) -> Void, commits: Bool)] = [
                    ("commit", { $0.exitCommit() }, true),
                    ("revert", { $0.exitRevert() }, false),
                    ("discard", { $0.exitDiscard() }, false),
                ]
                for exit in exits {
                    it("inherits parent warmth and restores the expected addresses after child \(exit.name) from Berlin") {
                        let forks = HardFork.allCases.drop(while: { $0 != .Berlin })
                        expect(forks.first).to(equal(.Berlin))
                        for fork in forks {
                            let state = MemoryState(gasLimit: 0, backend: MockBackend(), hardFork: fork)
                            let executor = Executor(state: state)
                            let detail = "fork \(fork)"
                            expect(executor.isCold(address: a)).to(beTrue(), description: detail)
                            executor.warmTarget(address: a)
                            expect(executor.isCold(address: a)).to(beFalse(), description: detail)
                            expect(state.metadata.accessed?.addresses).to(equal(Set([a])), description: detail)

                            state.enter(gasLimit: 0, isStatic: false)
                            expect(executor.isCold(address: a)).to(beFalse(), description: detail)
                            expect(executor.isCold(address: b)).to(beTrue(), description: detail)
                            executor.warmTarget(address: b)
                            expect(executor.isCold(address: b)).to(beFalse(), description: detail)
                            expect(state.metadata.accessed?.addresses).to(equal(Set([b])), description: detail)
                            expect(state.parent?.metadata.accessed?.addresses).to(equal(Set([a])), description: detail)

                            let c = TestHandler.address3
                            state.enter(gasLimit: 0, isStatic: true)
                            expect(executor.isCold(address: c)).to(beTrue(), description: detail)
                            executor.warmTarget(address: c)
                            expect(executor.isCold(address: c)).to(beFalse(), description: detail)

                            state.enter(gasLimit: 0, isStatic: true)
                            for address in [a, b, c] {
                                expect(executor.isCold(address: address)).to(beFalse(), description: "fork \(fork), address \(address)")
                            }

                            expect(state.metadata.accessed?.addresses).to(beEmpty(), description: detail)

                            state.exitRevert()
                            expect(executor.isCold(address: c)).to(beFalse(), description: detail)

                            state.exitRevert()
                            expect(executor.isCold(address: c)).to(beTrue(), description: detail)

                            exit.apply(state)
                            expect(executor.isCold(address: b)).to(equal(!exit.commits), description: detail)
                            expect(state.metadata.accessed?.addresses).to(equal(exit.commits ? Set([a, b]) : Set([a])), description: detail)
                        }
                    }

                    it("inherits parent warmth and restores the expected slots after child \(exit.name) from Berlin") {
                        let parent = MemoryState.Storage(address: a, index: .MAX)
                        let child = MemoryState.Storage(address: b, index: .MAX)
                        let forks = HardFork.allCases.drop(while: { $0 != .Berlin })
                        expect(forks.first).to(equal(.Berlin))

                        for fork in forks {
                            let detail = "fork \(fork)"
                            let state = MemoryState(gasLimit: 0, backend: MockBackend(), hardFork: fork)
                            let executor = Executor(state: state)
                            expect(executor.isCold(address: a, index: .MAX)).to(beTrue(), description: detail)

                            executor.warmTarget(address: a, index: .MAX)
                            state.enter(gasLimit: 0, isStatic: true)

                            expect(executor.isCold(address: a, index: .MAX)).to(beFalse(), description: detail)
                            expect(executor.isCold(address: b, index: .MAX)).to(beTrue(), description: detail)
                            executor.warmTarget(address: b, index: .MAX)
                            expect(state.metadata.accessed?.storage).to(equal(Set([child])), description: detail)
                            expect(state.parent?.metadata.accessed?.storage).to(equal(Set([parent])), description: detail)

                            state.enter(gasLimit: 0, isStatic: true)
                            expect(executor.isCold(address: a, index: .MAX)).to(beFalse(), description: detail)
                            expect(executor.isCold(address: b, index: .MAX)).to(beFalse(), description: detail)

                            state.exitRevert()

                            exit.apply(state)
                            expect(executor.isCold(address: a, index: .MAX)).to(beFalse(), description: detail)
                            expect(executor.isCold(address: b, index: .MAX)).to(equal(!exit.commits), description: detail)
                            expect(state.metadata.accessed?.storage).to(equal(exit.commits ? Set([parent, child]) : Set([parent])), description: detail)
                            expect(state.metadata.accessed?.addresses).to(beEmpty(), description: detail)
                        }
                    }
                }

                it("charges SLOAD 100 for a listed slot and 2100 for its unlisted neighbor on first use") {
                    let key = H256(from: U256(from: 7))
                    let adjacent = H256(from: U256(from: 8))
                    let context = Machine.Context(targetAddress: a, callerAddress: b, callValue: .ZERO)
                    let forks = HardFork.allCases.drop(while: { $0 != .Berlin })
                    expect(forks.first).to(equal(.Berlin))

                    for fork in forks {
                        let detail = "fork \(fork)"
                        let backend = MockBackend()
                        backend.storages[a] = [key: .MAX]

                        let state = MemoryState(gasLimit: 2200, backend: backend, hardFork: fork)
                        let executor = Executor(state: state)
                        executor.warmAddressesAndStorage(caller: b, address: a, accessList: [.init(address: a, storageKeys: [key])])
                        state.enter(gasLimit: 2200, isStatic: true)
                        let readPair = machine(executor, code: [Opcode.SLOAD.rawValue, Opcode.SLOAD.rawValue], gas: 2200, context: context)

                        expect(readPair.stack.push(value: U256(from: key))).to(beSuccess(), description: detail)
                        readPair.step()

                        expect(readPair.gas.remaining).to(equal(2100), description: detail)
                        expect(readPair.stack.data).to(equal([.MAX]), description: detail)
                        expect(state.metadata.accessed?.storage).to(beEmpty(), description: detail)

                        expect(readPair.stack.push(value: U256(from: adjacent))).to(beSuccess(), description: detail)
                        readPair.evalLoop()

                        expect(readPair.machineStatus).to(equal(.Exit(.Success(.Stop))), description: detail)
                        expect(readPair.gas.remaining).to(equal(0), description: detail)
                        expect(readPair.stack.data).to(equal([.MAX, .ZERO]), description: detail)
                        expect(state.metadata.accessed?.storage).to(equal(Set([MemoryState.Storage(address: a, index: adjacent)])), description: detail)
                    }
                }

                it("charges 2600 gas for the first BALANCE of 0x01 with an empty journal and 100 for the next") {
                    let address = H160(from: [UInt8](repeating: 0, count: 19) + [1])
                    let balance = U256(from: 42)
                    let forks = HardFork.allCases.drop(while: { $0 != .Berlin })
                    expect(forks.first).to(equal(.Berlin))
                    for fork in forks {
                        let detail = "fork \(fork)"
                        let backend = MockBackend()
                        backend.accounts[address] = BasicAccount(balance: balance, nonce: 0)
                        let state = MemoryState(gasLimit: 2700, backend: backend, hardFork: fork)
                        let m = machine(Executor(state: state), code: [Opcode.BALANCE.rawValue, Opcode.BALANCE.rawValue], gas: 2700)

                        expect(state.metadata.accessed?.addresses).to(beEmpty(), description: detail)
                        expect(m.stack.push(value: U256(from: 1))).to(beSuccess(), description: detail)

                        m.step()

                        expect(m.gas.remaining).to(equal(100), description: detail)
                        expect(state.metadata.accessed?.addresses).to(equal(Set([address])), description: detail)
                        expect(m.stack.data).to(equal([balance]), description: detail)
                        expect(m.stack.push(value: U256(from: 1))).to(beSuccess(), description: detail)

                        m.evalLoop()

                        expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))), description: detail)
                        expect(m.gas.remaining).to(equal(0), description: detail)
                        expect(m.stack.data).to(equal([balance, balance]), description: detail)
                    }
                }

                for fork in [HardFork.Berlin, .Osaka] {
                    it("charges SLOAD 2100 then 100 in a child and restores the cold price on revert on \(fork)") {
                        let state = MemoryState(gasLimit: 2200, backend: MockBackend(), hardFork: fork)
                        let executor = Executor(state: state)
                        state.enter(gasLimit: 2200, isStatic: true)
                        let reads = machine(executor, code: [Opcode.SLOAD.rawValue, Opcode.SLOAD.rawValue], gas: 2200)
                        expect(reads.stack.push(value: .ZERO)).to(beSuccess())

                        reads.step()
                        expect(reads.gas.remaining).to(equal(100))

                        reads.evalLoop()
                        expect(reads.machineStatus).to(equal(.Exit(.Success(.Stop))))
                        expect(reads.gas.remaining).to(equal(0))
                        expect(reads.stack.data).to(equal([.ZERO]))

                        state.exitRevert()

                        let retry = machine(executor, code: [Opcode.SLOAD.rawValue], gas: 2100)
                        expect(retry.stack.push(value: .ZERO)).to(beSuccess())

                        retry.evalLoop()
                        expect(retry.machineStatus).to(equal(.Exit(.Success(.Stop))))
                        expect(retry.gas.remaining).to(equal(0))
                        expect(retry.stack.data).to(equal([.ZERO]))
                    }

                    it("charges the cold and warm EXTCODESIZE prices and restores the cold price after revert on \(fork)") {
                        let backend = MockBackend()
                        backend.codes = [a: [0x00], b: [0x60, 0x01]]
                        let state = MemoryState(gasLimit: 0, backend: backend, hardFork: fork)
                        let executor = Executor(state: state)
                        let readA = [Opcode.PUSH20.rawValue] + a.BYTES + [Opcode.EXTCODESIZE.rawValue]
                        let pair = machine(executor, code: readA + readA, gas: 2706)

                        pair.evalLoop()
                        expect(pair.machineStatus).to(equal(.Exit(.Success(.Stop))))
                        expect(pair.gas.remaining).to(equal(0))
                        expect(pair.stack.data).to(equal([U256(from: 1), U256(from: 1)]))
                        expect(state.metadata.accessed?.addresses).to(equal(Set([a])))

                        func readColdB() {
                            let m = machine(executor, code: [Opcode.EXTCODESIZE.rawValue], gas: 2600)
                            expect(m.stack.push(value: U256(from: H256(from: b)))).to(beSuccess())

                            m.evalLoop()

                            expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                            expect(m.gas.remaining).to(equal(0))
                            expect(m.stack.data).to(equal([U256(from: 2)]))
                        }

                        state.enter(gasLimit: 0, isStatic: false)
                        readColdB()
                        expect(state.metadata.accessed?.addresses).to(equal(Set([b])))

                        state.exitRevert()
                        expect(state.metadata.accessed?.addresses).to(equal(Set([a])))
                        readColdB()
                        expect(state.metadata.accessed?.addresses).to(equal(Set([a, b])))
                    }

                    it("charges EXTCODECOPY 100 gas for an inherited address without warming it in the child on \(fork)") {
                        let state = MemoryState(gasLimit: 0, backend: MockBackend(), hardFork: fork)
                        let executor = Executor(state: state)
                        executor.warmTarget(address: a)
                        state.enter(gasLimit: 0, isStatic: false)
                        let m = machine(executor, code: [Opcode.EXTCODECOPY.rawValue], gas: 100)
                        for operand: U256 in [.ZERO, .ZERO, .ZERO, U256(from: H256(from: a))] {
                            expect(m.stack.push(value: operand)).to(beSuccess())
                        }

                        m.evalLoop()

                        expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                        expect(m.gas.remaining).to(equal(0))
                        expect(m.stack.data).to(beEmpty())
                        expect(state.metadata.accessed?.addresses).to(beEmpty())
                        expect(state.parent?.metadata.accessed?.addresses).to(equal(Set([a])))

                        state.exitRevert()
                    }
                }
            }

            context("InterpreterHandler conformance") {
                let a = H160(from: [UInt8](repeating: 0x11, count: 20))
                let b = H160(from: [UInt8](repeating: 0x22, count: 20))
                let key = H256(from: U256(from: 7))

                it("reads balances from the backend, local accounts and parent substates") {
                    let backend = MockBackend()
                    backend.accounts[a] = BasicAccount(balance: U256(from: 100), nonce: 0)
                    let state = MemoryState(gasLimit: 1000, backend: backend, hardFork: .Berlin)
                    let handler: InterpreterHandler = Executor(state: state)
                    expect(handler.balance(address: a)).to(equal(U256(from: 100)))
                    expect(backend.basicRequests).to(equal([a]))

                    state.touch(address: a)
                    let transfer = Transfer(source: a, target: b, value: U256(from: 30))
                    expect(state.transfer(transfer: transfer)).to(beSuccess())

                    backend.basicRequests = []
                    expect(handler.balance(address: a)).to(equal(U256(from: 70)))
                    expect(handler.balance(address: b)).to(equal(U256(from: 30)))

                    state.enter(gasLimit: 100, isStatic: false)
                    expect(handler.balance(address: a)).to(equal(U256(from: 70)))
                    expect(backend.basicRequests).to(beEmpty())
                    expect(state.accounts).to(beEmpty())
                }

                it("returns own code with local and parent overrides, including empty code") {
                    let marker: [UInt8] = [0xef, 0x01, 0x00] + b.BYTES
                    for local: [UInt8] in [[], [0x60, 0x01]] {
                        let backend = MockBackend()
                        backend.codes[a] = marker
                        backend.codes[b] = [0xfe]

                        let state = MemoryState(gasLimit: 1000, backend: backend, hardFork: .Prague)
                        let handler: InterpreterHandler = Executor(state: state)

                        expect(handler.code(address: a)).to(equal(marker))
                        expect(backend.codeRequests).to(equal([a]))

                        state.setCode(address: a, code: local)
                        backend.codeRequests = []
                        expect(handler.code(address: a)).to(equal(local))

                        state.enter(gasLimit: 100, isStatic: false)
                        expect(handler.code(address: a)).to(equal(local))
                        expect(backend.codeRequests).to(beEmpty())
                        expect(state.metadata.accessedData()?.addresses).to(beEmpty())
                    }
                }

                it("uses account presence alone before Spurious Dragon") {
                    let forks = HardFork.allCases.prefix(while: { $0 != .SpuriousDragon })
                    expect(forks.last).to(equal(.Tangerine))

                    for fork in forks {
                        let backend = MockBackend()
                        backend.accounts[a] = .default
                        let state = MemoryState(gasLimit: 1000, backend: backend, hardFork: fork)
                        let executor = Executor(state: state)

                        expect(executor.exists(address: a)).to(beTrue())
                        expect(executor.exists(address: b)).to(beFalse())
                        expect(backend.codeHashRequests).to(beEmpty())
                        expect(executor.codeHash(address: a)).to(equal(.KECCAK_EMPTY))
                        expect(executor.codeHash(address: b)).to(equal(.ZERO))
                        expect(backend.existsRequests).to(equal([a, b, a, b]))
                        expect(backend.basicRequests).to(beEmpty())
                        expect(backend.hasCodeRequests).to(beEmpty())
                        expect(backend.codeHashRequests).to(equal([a, b]))
                        expect(backend.codeRequests).to(beEmpty())
                        expect(state.accounts).to(beEmpty())

                        state.touch(address: b)
                        expect(executor.exists(address: b)).to(beTrue())
                        expect(executor.codeHash(address: b)).to(equal(.KECCAK_EMPTY))
                        expect(backend.codeHashRequests).to(equal([a, b]))
                    }
                }

                it("distinguishes dead and live accounts from Spurious Dragon") {
                    let forks = HardFork.allCases.drop(while: { $0 != .SpuriousDragon })
                    expect(forks.first).to(equal(.SpuriousDragon))

                    let stopHash = try! H256.fromString(hex: "bc36789e7a1e281436464229828f817d6612f7b477d66591ff96a9e064bcc98a").get()
                    let cases: [(name: String, account: BasicAccount?, code: [UInt8], storage: [H256: H256]?, hash: H256)] = [
                        ("absent", nil, [], nil, .ZERO),
                        ("empty", .default, [], nil, .ZERO),
                        ("storage only", .default, [], [key: .MAX], .ZERO),
                        ("balance only", BasicAccount(balance: U256(from: 1), nonce: 0), [], nil, .KECCAK_EMPTY),
                        ("nonce only", BasicAccount(balance: .ZERO, nonce: 1), [], nil, .KECCAK_EMPTY),
                        ("code only", .default, [0x00], nil, stopHash),
                    ]

                    for fork in forks {
                        for item in cases {
                            let backend = MockBackend()
                            backend.accounts[a] = item.account
                            if !item.code.isEmpty {
                                backend.codes[a] = item.code
                            }

                            backend.storages[a] = item.storage
                            let state = MemoryState(gasLimit: 1000, backend: backend, hardFork: fork)
                            let executor = Executor(state: state)
                            let detail = "fork \(fork), \(item.name)"

                            expect(executor.exists(address: a)).to(equal(item.hash != .ZERO), description: detail)
                            expect(backend.existsRequests).to(equal([a]), description: detail)
                            expect(backend.basicRequests).to(equal(item.account == nil ? [] : [a]), description: detail)
                            expect(backend.hasCodeRequests).to(equal(item.account == .default ? [a] : []), description: detail)
                            expect(backend.codeHashRequests).to(beEmpty(), description: detail)

                            expect(executor.codeHash(address: a)).to(equal(item.hash), description: detail)
                            expect(backend.codeHashRequests).to(equal([a]), description: detail)
                            expect(backend.codeRequests).to(beEmpty(), description: detail)
                            expect(state.accounts).to(beEmpty(), description: detail)
                        }
                    }
                }

                it("reads only the raw hash for contracts and reuses it on every fork") {
                    let hash = try! H256.fromString(hex: "bc36789e7a1e281436464229828f817d6612f7b477d66591ff96a9e064bcc98a").get()
                    for fork in HardFork.allCases {
                        for nonce: UInt64 in [0, 1] {
                            let backend = MockBackend()
                            backend.accounts[a] = BasicAccount(balance: .ZERO, nonce: nonce)

                            backend.codes[a] = [0x00]
                            let state = MemoryState(gasLimit: 1000, backend: backend, hardFork: fork)
                            let executor = Executor(state: state)
                            let detail = "fork \(fork), nonce \(nonce)"

                            for _ in 0 ..< 2 {
                                expect(executor.codeHash(address: a)).to(equal(hash), description: detail)
                            }

                            expect(backend.codeHashRequests).to(equal([a]), description: detail)
                            expect(backend.existsRequests).to(beEmpty(), description: detail)
                            expect(backend.basicRequests).to(beEmpty(), description: detail)
                            expect(backend.hasCodeRequests).to(beEmpty(), description: detail)
                            expect(backend.codeRequests).to(beEmpty(), description: detail)
                        }
                    }
                }

                it("uses the local designation hash and local balance after clearing code") {
                    let backend = MockBackend()
                    let state = MemoryState(gasLimit: 1000, backend: backend, hardFork: .Prague)
                    let handler: InterpreterHandler = Executor(state: state)
                    state.setCode(address: a, code: [0xef, 0x01, 0x00] + [UInt8](repeating: 0x11, count: 20))
                    backend.basicRequests = []

                    let hash = try! H256.fromString(hex: "dfe7c7677e3d245aaff2e3e94db902f5fb37475eb611959c71ee641508dcf49a").get()
                    expect(handler.codeHash(address: a)).to(equal(hash))

                    state.enter(gasLimit: 100, isStatic: false)
                    expect(handler.codeHash(address: a)).to(equal(hash))

                    state.setCode(address: a, code: [])
                    expect(handler.codeHash(address: a)).to(equal(H256.ZERO))

                    state.deposit(address: a, value: U256(from: 1))
                    expect(handler.codeHash(address: a)).to(equal(H256.KECCAK_EMPTY))

                    state.exitRevert()
                    expect(handler.codeHash(address: a)).to(equal(hash))
                    expect(backend.existsRequests).to(beEmpty())
                    expect(backend.hasCodeRequests).to(beEmpty())
                    expect(backend.codeHashRequests).to(beEmpty())
                    expect(backend.basicRequests).to(beEmpty())
                    expect(backend.codeRequests).to(beEmpty())
                }

                it("forwards account and environment reads in every hard fork") {
                    let designation: [UInt8] = [0xef, 0x01, 0x00] + b.BYTES
                    for fork in HardFork.allCases {
                        let backend = MockBackend()
                        backend.accounts[a] = BasicAccount(balance: U256(from: 100), nonce: 0)
                        backend.codes[a] = designation

                        let state = MemoryState(gasLimit: 1000, backend: backend, hardFork: fork)
                        let handler: InterpreterHandler = Executor(state: state)

                        expect(handler.balance(address: a)).to(equal(U256(from: 100)), description: "fork \(fork)")
                        expect(handler.code(address: a)).to(equal(designation), description: "fork \(fork)")
                        expect(handler.gasPrice()).to(equal(U256(from: 333)))
                        expect(handler.origin()).to(equal(H160(from: [UInt8](repeating: 0x0a, count: 20))))
                        expect(handler.chainId()).to(equal(U256(from: 1)))
                        expect(handler.coinbase()).to(equal(H160(from: [UInt8](repeating: 0x0b, count: 20))))
                        expect(handler.blockHash(number: .ZERO)).to(equal(H256(from: U256(from: 100))))
                        expect(handler.blockHash(number: U256(from: 1))).to(beNil())
                        expect(handler.blockTimestamp()).to(equal(U256(from: 1234567890)))
                        expect(handler.blockNumber()).to(equal(U256(from: 1000)))
                        expect(handler.blockDifficulty()).to(equal(U256(from: 999)))
                        expect(handler.blockRandomness()).to(equal(H256(from: U256(from: 22))))

                        backend.randomness = nil
                        expect(handler.blockRandomness()).to(beNil())
                        expect(handler.blockGasLimit()).to(equal(U256(from: 8000000)))
                        expect(handler.blockBaseFeePerGas()).to(equal(U256(from: 300)))
                        expect(handler.blobBaseFee()).to(equal(U128(from: 410)))
                        expect(handler.getBlobHash(index: 0)).to(equal(U256(from: 601)))
                        expect(handler.getBlobHash(index: UInt.max)).to(beNil())
                        expect(state.accounts).to(beEmpty())
                    }
                }

                it("follows the current static flag and inherits it in child substates") {
                    for fork in HardFork.allCases {
                        for isStatic in [false, true] {
                            let metadata = MemoryState.Metadata(gasometer: Gas(limit: 1000), isStatic: isStatic, depth: nil,
                                                                hardFork: fork)
                            let state = MemoryState(metadata: metadata, backend: MockBackend())
                            let handler: InterpreterHandler = Executor(state: state)
                            expect(handler.isStatic()).to(equal(isStatic), description: "fork \(fork)")

                            state.enter(gasLimit: 100, isStatic: false)
                            expect(handler.isStatic()).to(equal(isStatic), description: "fork \(fork)")

                            state.exitRevert()
                            state.enter(gasLimit: 100, isStatic: true)
                            expect(handler.isStatic()).to(beTrue(), description: "fork \(fork)")
                        }
                    }
                }

                it("appends logs to the current substate and merges them only on commit") {
                    let first = Log(address: a, topics: [key], data: [0xaa])
                    let second = Log(address: b, topics: [], data: [0xbb])
                    for fork in HardFork.allCases {
                        let state = MemoryState(gasLimit: 1000, backend: MockBackend(), hardFork: fork)
                        let handler: InterpreterHandler = Executor(state: state)
                        handler.log(address: a, topics: [key], data: [0xaa])

                        expect(state.logs).to(equal([first]), description: "fork \(fork)")

                        state.enter(gasLimit: 100, isStatic: false)
                        handler.log(address: b, topics: [], data: [0xbb])
                        expect(state.logs).to(equal([second]), description: "fork \(fork)")
                        expect(state.parent?.logs).to(equal([first]), description: "fork \(fork)")

                        state.exitCommit()
                        expect(state.logs).to(equal([first, second]), description: "fork \(fork)")

                        state.enter(gasLimit: 100, isStatic: false)
                        handler.log(address: a, topics: [], data: [])
                        expect(state.logs).to(equal([Log(address: a, topics: [], data: [])]), description: "fork \(fork)")

                        state.exitRevert()
                        expect(state.logs).to(equal([first, second]), description: "fork \(fork)")
                    }
                }

                it("keeps original storage separate from current writes and reverts child changes") {
                    for fork in HardFork.allCases {
                        let backend = MockBackend()
                        backend.storages[a] = [key: H256(from: U256(from: 42))]
                        let state = MemoryState(gasLimit: 1000, backend: backend, hardFork: fork)
                        let handler: InterpreterHandler = Executor(state: state)

                        expect(handler.storage(address: a, index: key)).to(equal(H256(from: U256(from: 42))))
                        expect(handler.originalStorage(address: a, index: key)).to(equal(H256(from: U256(from: 42))))
                        expect(handler.originalStorage(address: b, index: key)).to(equal(H256.ZERO))
                        expect(handler.storage(address: b, index: key)).to(equal(H256.ZERO))

                        handler.setStorage(address: a, index: key, value: .MAX)
                        state.enter(gasLimit: 100, isStatic: false)
                        expect(handler.storage(address: a, index: key)).to(equal(H256.MAX))

                        handler.setStorage(address: a, index: key, value: .ZERO)
                        expect(handler.storage(address: a, index: key)).to(equal(H256.ZERO))
                        expect(handler.originalStorage(address: a, index: key)).to(equal(H256(from: U256(from: 42))))

                        state.exitRevert()
                        expect(handler.storage(address: a, index: key)).to(equal(H256.MAX))
                        expect(backend.storages[a]?[key]).to(equal(H256(from: U256(from: 42))))
                    }
                }

                it("stores full-width transient words on every fork and rolls back child writes") {
                    let value = U256(from: [1, 2, 3, 4])
                    for fork in HardFork.allCases {
                        let state = MemoryState(gasLimit: 1000, backend: MockBackend(), hardFork: fork)
                        let handler: InterpreterHandler = Executor(state: state)
                        expect(handler.tload(address: a, index: key)).to(equal(.ZERO), description: "fork \(fork)")

                        handler.tstore(address: a, index: key, value: value)
                        expect(state.getTStorage(address: a, key: key)).to(equal(H256(l0: 4, l1: 3, l2: 2, l3: 1)), description: "fork \(fork)")

                        state.enter(gasLimit: 100, isStatic: false)
                        expect(handler.tload(address: a, index: key)).to(equal(value), description: "fork \(fork)")

                        handler.tstore(address: a, index: key, value: .ZERO)
                        expect(handler.tload(address: a, index: key)).to(equal(.ZERO), description: "fork \(fork)")

                        state.exitRevert()
                        expect(handler.tload(address: a, index: key)).to(equal(value), description: "fork \(fork)")
                        expect(handler.tload(address: b, index: key)).to(equal(.ZERO), description: "fork \(fork)")
                    }
                }

                it("rejects TLOAD and TSTORE in Shanghai before charging gas or changing the stack or journal") {
                    let state = MemoryState(gasLimit: 100, backend: MockBackend(), hardFork: .Shanghai)
                    let executor = Executor(state: state)
                    let context = Machine.Context(targetAddress: a, callerAddress: b, callValue: .ZERO)
                    let word = U256(from: key)
                    let cases: [(Opcode, [U256])] = [(.TLOAD, [word]), (.TSTORE, [.MAX, word])]
                    for (opcode, operands) in cases {
                        let m = Machine(data: [], code: [opcode.rawValue], gasLimit: 100, memoryLimit: 0,
                                        context: context, handler: executor, hardFork: .Shanghai)
                        for operand in operands {
                            expect(m.stack.push(value: operand)).to(beSuccess())
                        }

                        m.evalLoop()

                        expect(m.machineStatus).to(equal(.Exit(.Error(.HardForkNotActive))))
                        expect(m.gas.remaining).to(equal(100))
                        expect(m.stack.data).to(equal(operands))
                        expect(state.tstorages).to(beEmpty())
                    }
                }

                it("connects storage opcodes to state and rejects writes in static calls") {
                    let operations: [(Opcode, Opcode, UInt64)] = [(.SSTORE, .SLOAD, 77791), (.TSTORE, .TLOAD, 99791)]
                    for (store, load, remaining) in operations {
                        for isStatic in [false, true] {
                            let metadata = MemoryState.Metadata(gasometer: Gas(limit: 100000), isStatic: isStatic, depth: nil, hardFork: .Cancun)
                            let state = MemoryState(metadata: metadata, backend: MockBackend())
                            let executor = Executor(state: state)
                            let code: [UInt8] = [Opcode.PUSH1.rawValue, 42, Opcode.PUSH1.rawValue, 7, store.rawValue, Opcode.PUSH1.rawValue, 7, load.rawValue]
                            let m = Machine(data: [], code: code, gasLimit: 100000, memoryLimit: 1024, context: TestMachine.defaultContext(), handler: executor, hardFork: .Cancun)

                            m.evalLoop()

                            if isStatic {
                                expect(m.machineStatus).to(equal(.Exit(.Error(.WriteInStaticContext))))
                                expect(m.gas.remaining).to(equal(99994))
                                expect(state.storages).to(beEmpty())
                                expect(state.tstorages).to(beEmpty())
                            } else {
                                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                                expect(m.stack.data).to(equal([U256(from: 42)]))
                                expect(m.gas.remaining).to(equal(remaining))
                            }
                            expect(state.metadata.gasometer.remaining).to(equal(100000))
                        }
                    }
                }

                it("supplies environment opcodes without charging metadata or double-charging the machine") {
                    let state = MemoryState(gasLimit: 1000, backend: MockBackend(), hardFork: .Istanbul)
                    let executor = Executor(state: state)
                    let before = state.metadata
                    let code: [UInt8] = [Opcode.GASPRICE.rawValue, Opcode.CHAINID.rawValue, Opcode.COINBASE.rawValue]
                    let m = Machine(data: [], code: code, gasLimit: 100, memoryLimit: 1024, context: TestMachine.defaultContext(), handler: executor, hardFork: .Istanbul)
                    expect(executor.beforeOpcodeExecution(machine: m, opcode: nil)).to(beNil())

                    m.evalLoop()

                    let coinbase = U256(from: H256(from: H160(from: [UInt8](repeating: 0x0b, count: 20))))
                    expect(m.stack.data).to(equal([U256(from: 333), U256(from: 1), coinbase]))
                    expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                    expect(m.gas.remaining).to(equal(94))
                    expect(state.metadata).to(equal(before))
                }
            }

            context("initialization") {
                it("keeps the given state by identity and leaves it untouched") {
                    let backend = MockBackend()
                    let state = MemoryState(gasLimit: 1000, backend: backend, hardFork: .Berlin)
                    let executor = Executor(state: state, memoryLimit: 32)

                    expect(executor.state === state).to(beTrue())
                    expect(state.parent).to(beNil())
                    expect(state.accounts).to(beEmpty())
                    expect(state.metadata.gasometer.remaining).to(equal(1000))
                    expect(state.metadata.depth).to(beNil())
                    expect(backend.basicRequests).to(beEmpty())
                    expect(backend.codeRequests).to(beEmpty())
                    expect(backend.codeHashRequests).to(beEmpty())
                    expect(backend.hasCodeRequests).to(beEmpty())
                }

                it("uses the hard fork of the supplied state") {
                    for fork in HardFork.allCases {
                        let state = MemoryState(gasLimit: 0, backend: MockBackend(), hardFork: fork)
                        let executor = Executor(state: state, memoryLimit: 0)

                        expect(executor.hardFork).to(equal(fork), description: "fork \(fork)")
                    }
                }

                it("stores an explicit memory limit, including the maximum") {
                    for limit in [0, 1 << 20, Int.max] {
                        let state = MemoryState(gasLimit: 0, backend: MockBackend(), hardFork: .Frontier)
                        let executor = Executor(state: state, memoryLimit: limit)

                        expect(executor.memoryLimit).to(equal(limit), description: "limit \(limit)")
                    }
                }

                it("defaults the memory limit to Int.max in every hard fork") {
                    for fork in HardFork.allCases {
                        let state = MemoryState(gasLimit: 0, backend: MockBackend(), hardFork: fork)
                        let executor = Executor(state: state)

                        expect(executor.memoryLimit).to(equal(Int.max), description: "fork \(fork)")
                    }
                }

                it("limits the call depth to 1024") {
                    expect(Executor.callStackLimit).to(equal(1024))
                }

                it("shares one state between executors and keeps different states apart") {
                    let shared = MemoryState(gasLimit: 0, backend: MockBackend(), hardFork: .Osaka)
                    let other = MemoryState(gasLimit: 0, backend: MockBackend(), hardFork: .Osaka)
                    let first = Executor(state: shared, memoryLimit: 0)
                    let second = Executor(state: shared, memoryLimit: 0)
                    let third = Executor(state: other, memoryLimit: 0)

                    expect(first.state === second.state).to(beTrue())
                    expect(first.state === third.state).to(beFalse())
                }
            }
        }
    }
}
