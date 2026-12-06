@testable import Interpreter
import Nimble
import PrimitiveTypes
import Quick

final class InstructionExtCodeHashSpec: QuickSpec {
    // Rust sha3::Keccak256 of 0xef0100 followed by twenty 0x11 bytes.
    private static var delegationHash: H256 {
        try! H256.fromString(hex: "dfe7c7677e3d245aaff2e3e94db902f5fb37475eb611959c71ee641508dcf49a").get()
    }

    private static var prices: [(HardFork, UInt64)] {
        [
            (.Constantinople, 400), (.Istanbul, 700), (.Berlin, 2600), (.London, 2600),
            (.Paris, 2600), (.Shanghai, 2600), (.Cancun, 2600), (.Prague, 2600), (.Osaka, 2600)
        ]
    }

    override class func spec() {
        describe("Instruction EXTCODEHASH") {
            let address = TestHandler.address1
            let word = U256(from: H256(from: address))
            let hash = try! H256.fromString(hex: "4e03657aea45a94fc7d47ba826c8d667c0d1e6e33a64a036ec44f58fa12d6c45").get()

            it("charges exact gas and uses the supplied hash on every active hard fork") {
                for (fork, coldCost) in Self.prices {
                    let tracksAccess = coldCost == 2600
                    for warm in [false, true] {
                        for expected in [H256.ZERO, .KECCAK_EMPTY, hash, .MAX] {
                            let cost = warm && tracksAccess ? 100 : coldCost
                            let m = TestMachine.machine(opcodes: [.EXTCODEHASH], gasLimit: cost, memoryLimit: 0, hardFork: fork)
                            let handler = m.handler as! TestHandler
                            handler.codeHashes[address] = expected
                            handler.codes[address] = [0xfe]
                            if warm {
                                handler.accessedAddresses.insert(address)
                            }
                            expect(m.stack.push(value: U256(from: 99))).to(beSuccess())
                            expect(m.stack.push(value: word)).to(beSuccess())
                            let detail = "fork \(fork), warm \(warm), hash \(expected)"

                            m.evalLoop()

                            expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))), description: detail)
                            expect(m.stack.data).to(equal([U256(from: 99), U256(from: expected)]), description: detail)
                            expect(m.gas.remaining).to(equal(0), description: detail)
                            expect(handler.codeHashRequests).to(equal([address]), description: detail)
                            expect(handler.codeRequests).to(beEmpty(), description: detail)
                            expect(m.memory.effectiveLength).to(equal(0), description: detail)
                            expect(m.gas.memoryGas.gasCost).to(equal(0), description: detail)
                            expect(handler.isColdRequests).to(equal(tracksAccess ? [address] : []), description: detail)
                            expect(handler.warmTargetRequests).to(equal(tracksAccess && !warm ? [address] : []), description: detail)
                        }
                    }
                }
            }

            it("prices the executing account, its caller, the coinbase and a precompile by the journal alone") {
                let caller = TestHandler.address3
                let precompile = H160(from: [UInt8](repeating: 0, count: 19) + [1])
                let context = Machine.Context(targetAddress: address, callerAddress: caller, callValue: .ZERO)
                // TestHandler reports address1 as the origin and address2 as the coinbase.
                let roles: [(name: String, address: H160)] = [
                    ("executing account", address), ("caller", caller), ("coinbase", TestHandler.address2), ("precompile", precompile)
                ]
                for fork in HardFork.allCases.drop(while: { $0 != .Berlin }) {
                    for role in roles {
                        for warm in [false, true] {
                            let m = TestMachine.machine(opcode: .EXTCODEHASH, gasLimit: warm ? 100 : 2600, context: context, hardFork: fork)
                            let handler = m.handler as! TestHandler
                            handler.codeHashes[role.address] = hash
                            if warm {
                                handler.accessedAddresses.insert(role.address)
                            }
                            let detail = "fork \(fork), \(role.name), warm \(warm)"
                            expect(m.stack.push(value: U256(from: H256(from: role.address)))).to(beSuccess())

                            m.evalLoop()

                            expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))), description: detail)
                            expect(m.stack.data).to(equal([U256(from: hash)]), description: detail)
                            expect(m.gas.remaining).to(equal(0), description: detail)
                            expect(handler.isColdRequests).to(equal([role.address]), description: detail)
                            expect(handler.warmTargetRequests).to(equal(warm ? [] : [role.address]), description: detail)
                            expect(handler.codeHashRequests).to(equal([role.address]), description: detail)
                        }
                    }
                }
            }

            it("is unavailable before Constantinople, even with an empty stack") {
                for fork in [HardFork.Frontier, .Homestead, .Tangerine, .SpuriousDragon, .Byzantium] {
                    for count in [0, 1] {
                        let m = TestMachine.machine(opcodes: [.EXTCODEHASH], gasLimit: 10000, memoryLimit: 0, hardFork: fork)
                        if count == 1 {
                            expect(m.stack.push(value: word)).to(beSuccess())
                        }
                        let original = m.stack.data

                        m.evalLoop()

                        expect(m.machineStatus).to(equal(.Exit(.Error(.HardForkNotActive))))
                        expect(m.stack.data).to(equal(original))
                        expect(m.gas.remaining).to(equal(10000))
                        expect((m.handler as! TestHandler).codeHashRequests).to(beEmpty())
                        expect(m.handler.isCold(address: address)).to(beTrue())
                    }
                }
            }

            it("rejects stack underflow before gas or account access") {
                let m = TestMachine.machine(opcode: .EXTCODEHASH, gasLimit: 0)
                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Error(.StackUnderflow))))
                expect(m.stack.length).to(equal(0))
                expect(m.gas.remaining).to(equal(0))
                expect((m.handler as! TestHandler).codeHashRequests).to(beEmpty())
                expect(m.handler.isCold(address: .ZERO)).to(beTrue())
            }

            it("preserves the stack without requesting a hash when gas is insufficient") {
                for (fork, coldCost) in Self.prices {
                    for warm in [false, true] {
                        let cost = warm && coldCost == 2600 ? 100 : coldCost
                        for budget in [UInt64(0), cost - 1] {
                            let m = TestMachine.machine(opcodes: [.EXTCODEHASH], gasLimit: budget, memoryLimit: 0, hardFork: fork)
                            if warm {
                                m.handler.warmTarget(address: address)
                            }
                            expect(m.stack.push(value: word)).to(beSuccess())

                            m.evalLoop()

                            expect(m.machineStatus).to(equal(.Exit(.Error(.OutOfGas))))
                            expect(m.stack.data).to(equal([word]))
                            expect(m.gas.remaining).to(equal(budget))
                            expect((m.handler as! TestHandler).codeHashRequests).to(beEmpty())
                            expect((m.handler as! TestHandler).codeRequests).to(beEmpty())
                            expect(m.handler.isCold(address: address)).to(equal(!warm && coldCost != 2600))
                        }
                    }
                }
            }

            it("replaces a full stack's top and leaves memory unchanged") {
                let m = TestMachine.machine(opcode: .EXTCODEHASH, gasLimit: 2603)
                (m.handler as! TestHandler).codeHashes[address] = hash
                expect(m.resizeMemoryAndRecordGas(offset: 0, size: 32)).to(beTrue())
                expect(m.memory.set(offset: 0, value: [0xab], size: 1)).to(beSuccess())
                let memory = m.memory.get(offset: 0, size: 32)
                for _ in 0 ..< m.stack.limit - 1 {
                    expect(m.stack.push(value: .MAX)).to(beSuccess())
                }
                expect(m.stack.push(value: word)).to(beSuccess())

                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(m.stack.data).to(equal([U256](repeating: .MAX, count: m.stack.limit - 1) + [U256(from: hash)]))
                expect(m.gas.remaining).to(equal(0))
                expect(m.memory.get(offset: 0, size: 32)).to(equal(memory))
                expect(m.memory.effectiveLength).to(equal(32))
                expect(m.gas.memoryGas.gasCost).to(equal(3))
            }

            it("masks all high 96 address bits for lookup and warming") {
                for target in [H160.ZERO, address, H160.MAX] {
                    for bit in 160 ..< 256 {
                        let m = TestMachine.machine(opcode: .EXTCODEHASH, gasLimit: 100)
                        let handler = m.handler as! TestHandler
                        handler.codeHashes[target] = hash
                        m.handler.warmTarget(address: target)
                        let operand = U256(from: H256(from: target)) | (U256(from: 1) << bit)
                        expect(m.stack.push(value: operand)).to(beSuccess())

                        m.evalLoop()

                        expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))), description: "bit \(bit)")
                        expect(m.stack.data).to(equal([U256(from: hash)]), description: "bit \(bit)")
                        expect(m.gas.remaining).to(equal(0))
                        expect(handler.codeHashRequests).to(equal([target]))
                    }
                }
            }

            it("shares warming with EXTCODEHASH, EXTCODESIZE, EXTCODECOPY and BALANCE") {
                for other in [Opcode.EXTCODEHASH, .EXTCODESIZE, .EXTCODECOPY, .BALANCE] {
                    for hashFirst in [false, true] {
                        let order: [Opcode] = hashFirst ? [.EXTCODEHASH, other] : [other, .EXTCODEHASH]
                        let opcodes = order.flatMap { $0 == .EXTCODECOPY ? [$0] : [$0, .POP] }
                        let cost: UInt64 = other == .EXTCODECOPY ? 2702 : 2704
                        let m = TestMachine.machine(opcodes: opcodes, gasLimit: cost)
                        expect(m.stack.push(value: U256(from: 99))).to(beSuccess())
                        for opcode in order.reversed() {
                            if opcode == .EXTCODECOPY {
                                for _ in 0 ..< 3 {
                                    expect(m.stack.push(value: .ZERO)).to(beSuccess())
                                }
                            }
                            expect(m.stack.push(value: word)).to(beSuccess())
                        }

                        m.evalLoop()

                        expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                        expect(m.stack.data).to(equal([U256(from: 99)]))
                        expect(m.gas.remaining).to(equal(0))
                        expect(m.handler.isCold(address: address)).to(beFalse())
                    }
                }
            }

            it("distinguishes absent, empty, funded, nonce-only and code accounts through the backend") {
                for (present, balance, nonce, code, expected) in [
                    (false, UInt64(0), UInt64(0), [UInt8](), H256.ZERO),
                    (true, 0, 0, [], .ZERO),
                    (true, 1, 0, [], .KECCAK_EMPTY),
                    (true, 0, 1, [], .KECCAK_EMPTY),
                    (true, 0, 0, Array("abc".utf8), hash)
                ] {
                    let backend = MockBackend()
                    if present {
                        backend.accounts[address] = BasicAccount(balance: U256(from: balance), nonce: nonce)
                    }
                    if !code.isEmpty {
                        backend.codes[address] = code
                    }
                    let state = MemoryState(gasLimit: 10000, backend: backend, hardFork: .Prague)
                    let executor = Executor(state: state)
                    let m = Machine(data: [], code: [Opcode.EXTCODEHASH.rawValue], gasLimit: 2600, memoryLimit: 0, context: TestMachine.defaultContext(), state: ExecutionState(), handler: executor, hardFork: .Prague)
                    expect(m.stack.push(value: word)).to(beSuccess())

                    m.evalLoop()

                    expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                    expect(m.stack.data).to(equal([U256(from: expected)]))
                    expect(m.gas.remaining).to(equal(0))
                    expect(backend.existsRequests).to(equal(code.isEmpty ? [address] : []))
                    expect(backend.basicRequests).to(equal(present && code.isEmpty ? [address] : []))
                    expect(backend.hasCodeRequests).to(beEmpty())
                    expect(backend.codeHashRequests).to(equal([address]))
                    expect(backend.codeRequests).to(beEmpty())
                    expect(state.accounts).to(beEmpty())
                }
            }

            it("returns the sender's code hash before and after touching the account") {
                let backend = MockBackend()
                let state = MemoryState(gasLimit: 0, backend: backend, hardFork: .Berlin)
                let executor = Executor(state: state)
                let code = [UInt8](repeating: Opcode.EXTCODEHASH.rawValue, count: 2)
                let m = Machine(data: [], code: code, gasLimit: 2700, memoryLimit: 0, context: TestMachine.defaultContext(), state: ExecutionState(), handler: executor, hardFork: .Berlin)
                let sender = U256(from: H256(from: backend.sender))
                let expected = try! H256.fromString(hex: "4e4b4bb92618b6654d3c772ba45268ba364e65fb78ed2a6cd4898e1f3593bf21").get()

                expect(m.stack.push(value: sender)).to(beSuccess())
                m.step()
                state.touch(address: backend.sender)
                expect(m.stack.push(value: sender)).to(beSuccess())
                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(m.stack.data).to(equal([U256(from: expected), U256(from: expected)]))
                expect(m.gas.remaining).to(equal(0))
            }

            it("reuses the raw empty hash and applies EIP-1052 to the current balance") {
                let backend = MockBackend()
                let state = MemoryState(gasLimit: 0, backend: backend, hardFork: .Berlin)
                let executor = Executor(state: state)
                let code = [UInt8](repeating: Opcode.EXTCODEHASH.rawValue, count: 4)
                let m = Machine(data: [], code: code, gasLimit: 2900, memoryLimit: 0, context: TestMachine.defaultContext(), state: ExecutionState(), handler: executor, hardFork: .Berlin)

                expect(m.stack.push(value: word)).to(beSuccess())
                m.step()
                expect(backend.codeHashRequests).to(equal([address]))

                state.enter(gasLimit: 0, isStatic: false)
                state.deposit(address: address, value: U256(from: 1))
                for _ in 0 ..< 2 {
                    expect(m.stack.push(value: word)).to(beSuccess())
                    m.step()
                }
                expect(backend.codeHashRequests).to(equal([address]))

                state.exitRevert()
                expect(m.stack.push(value: word)).to(beSuccess())

                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                let emptyHash = U256(from: H256.KECCAK_EMPTY)
                expect(m.stack.data).to(equal([.ZERO, emptyHash, emptyHash, .ZERO]))
                expect(m.gas.remaining).to(equal(0))
                expect(backend.existsRequests).to(equal([address, address]))
                expect(backend.codeHashRequests).to(equal([address]))
                expect(backend.codeRequests).to(beEmpty())
            }

            it("hashes the own delegation indicator in a static call without accessing its target") {
                let backend = MockBackend()
                let state = MemoryState(gasLimit: 10000, backend: backend, hardFork: .Prague)
                let target = H160(from: [UInt8](repeating: 0x11, count: 20))
                state.setCode(address: address, code: [0xef, 0x01, 0x00] + target.BYTES)
                state.enter(gasLimit: 2600, isStatic: true)

                let executor = Executor(state: state)
                let m = Machine(data: [], code: [Opcode.EXTCODEHASH.rawValue], gasLimit: 2600, memoryLimit: 0, context: TestMachine.defaultContext(), state: ExecutionState(), handler: executor, hardFork: .Prague)
                expect(m.stack.push(value: word)).to(beSuccess())

                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(m.stack.data).to(equal([U256(from: Self.delegationHash)]))
                expect(m.gas.remaining).to(equal(0))
                expect(executor.isStatic()).to(beTrue())
                expect(backend.existsRequests).to(beEmpty())
                expect(backend.hasCodeRequests).to(beEmpty())
                expect(backend.codeHashRequests).to(beEmpty())
                expect(backend.basicRequests).to(equal([address]))
                expect(backend.codeRequests).to(beEmpty())
                expect(state.metadata.accessed?.addresses).to(equal([address]))
            }

            #if TRACING
            it("traces the address, hash and account access gas") {
                let m = TestMachine.machine(opcode: .EXTCODEHASH, gasLimit: 3000)
                m.trace = Trace(config: Trace.Config(callTrace: false, gasCalculation: true, stackInOut: true, hideUnchanged: false, hideMemory: false, hideStack: false, hideStorage: false, storageValueAsHex: false, opcodeAsHex: false), context: Trace.Context(address: .ZERO))
                (m.handler as! TestHandler).codeHashes[address] = hash
                expect(m.stack.push(value: word)).to(beSuccess())

                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(m.trace.data.first?.opcode).to(equal(.EXTCODEHASH))
                expect(m.trace.data.first?.stack?.data).to(equal([U256(from: hash)]))
                expect(m.trace.data.first?.tracedGas?.used).to(equal(2600))
                expect(m.trace.data.first?.tracedGas?.remaining).to(equal(400))
                #if TRACE_STACK_INOUT
                expect(m.trace.data.first?.stackOut).to(equal([word]))
                expect(m.trace.data.first?.stackIn).to(equal([U256(from: hash)]))
                #endif
            }
            #endif
        }
    }
}
