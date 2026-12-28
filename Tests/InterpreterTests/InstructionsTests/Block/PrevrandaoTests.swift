@testable import Interpreter
import Nimble
import PrimitiveTypes
import Quick

final class InstructionPrevrandaoSpec: QuickSpec {
    override class func spec() {
        describe("Instruction DIFFICULTY / PREVRANDAO") {
            // Keep the expected fork boundary independent of HardFork.isParis().
            let beforeParis = HardFork.allCases.prefix(while: { $0 != .Paris })
            let fromParis = HardFork.allCases.drop(while: { $0 != .Paris })
            let forkValues = HardFork.allCases.map { ($0, beforeParis.contains($0) ? U256(from: 999) : U256(from: 22)) }
            let values: [U256] = [
                .ZERO, U256(from: 1), U256(from: UInt64.max),
                U256(l0: 0, l1: 1, h0: 0, h1: 0), U256(l0: 1, l1: 1, h0: 0, h1: 0),
                U256(l0: 0, l1: 0, h0: 1, h1: 0),
                U256(l0: 0, l1: 0, h0: 0, h1: 1), .MAX,
            ]

            it("returns difficulty from Frontier through London even when randomness is supplied") {
                expect(beforeParis.last).to(equal(.London))
                for fork in beforeParis {
                    for value in values {
                        for randomness: H256? in [nil, .MAX] {
                            let m = TestMachine.machine(opcodes: [.PREVRANDAO], gasLimit: 2, memoryLimit: 0, hardFork: fork)
                            let handler = m.handler as! TestHandler
                            handler.blockDifficultyValue = value
                            handler.blockRandomnessValue = randomness
                            let detail = "fork \(fork), difficulty \(value), randomness \(String(describing: randomness))"
                            let push = m.stack.push(value: U256(from: 99))
                            expect(push).to(beSuccess(), description: detail)

                            m.evalLoop()

                            expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))), description: detail)
                            expect(m.stack.data).to(equal([U256(from: 99), value]), description: detail)
                            expect(m.gas.remaining).to(equal(0), description: detail)
                            expect(m.memory.effectiveLength).to(equal(0), description: detail)
                            expect(m.gas.memoryGas.gasCost).to(equal(0), description: detail)
                            expect(m.pc).to(equal(1), description: detail)
                            expect(handler.blockDifficultyRequests).to(equal(1), description: detail)
                            expect(handler.blockRandomnessRequests).to(equal(0), description: detail)
                        }
                    }
                }
            }

            it("returns randomness from Paris onward including zero and values below the PoS heuristic threshold") {
                expect(fromParis.first).to(equal(.Paris))
                for fork in fromParis {
                    for value in values {
                        let m = TestMachine.machine(opcodes: [.PREVRANDAO], gasLimit: 2, memoryLimit: 0, hardFork: fork)
                        let handler = m.handler as! TestHandler
                        handler.blockDifficultyValue = U256(from: 999)
                        handler.blockRandomnessValue = H256(from: value)
                        let detail = "fork \(fork), randomness \(value)"
                        let push = m.stack.push(value: U256(from: 99))
                        expect(push).to(beSuccess(), description: detail)

                        m.evalLoop()

                        expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))), description: detail)
                        expect(m.stack.data).to(equal([U256(from: 99), value]), description: detail)
                        expect(m.gas.remaining).to(equal(0), description: detail)
                        expect(m.memory.effectiveLength).to(equal(0), description: detail)
                        expect(m.gas.memoryGas.gasCost).to(equal(0), description: detail)
                        expect(m.pc).to(equal(1), description: detail)
                        expect(handler.blockDifficultyRequests).to(equal(0), description: detail)
                        expect(handler.blockRandomnessRequests).to(equal(1), description: detail)
                    }
                }
            }

            it("interprets all randomness bytes as a big-endian EVM word") {
                let expected = U256(l0: 0x1819_1A1B_1C1D_1E1F, l1: 0x1011_1213_1415_1617,
                                    h0: 0x0809_0A0B_0C0D_0E0F, h1: 0x0001_0203_0405_0607)
                for fork in fromParis {
                    let detail = "fork \(fork)"
                    let m = TestMachine.machine(opcodes: [.PREVRANDAO], gasLimit: 2, memoryLimit: 32, hardFork: fork)
                    let handler = m.handler as! TestHandler
                    handler.blockRandomnessValue = H256(from: (0 ..< 32).map { UInt8($0) })

                    m.evalLoop()

                    expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))), description: detail)
                    expect(m.stack.data).to(equal([expected]), description: detail)
                    expect(m.gas.remaining).to(equal(0), description: detail)
                    expect(handler.blockDifficultyRequests).to(equal(0), description: detail)
                    expect(handler.blockRandomnessRequests).to(equal(1), description: detail)
                }
            }

            it("reports missing randomness as a host failure from Paris without reading difficulty") {
                expect(fromParis.first).to(equal(.Paris))
                for fork in fromParis {
                    let m = TestMachine.machine(opcodes: [.PREVRANDAO, .POP], gasLimit: 5, memoryLimit: 32, hardFork: fork)
                    let handler = m.handler as! TestHandler
                    handler.blockRandomnessValue = nil
                    let detail = "fork \(fork)"
                    let push = m.stack.push(value: U256(from: 99))
                    expect(push).to(beSuccess(), description: detail)

                    m.evalLoop()

                    expect(m.machineStatus).to(equal(.Exit(.Fatal(.MissingBlockRandomness))), description: detail)
                    expect(m.gas.remaining).to(equal(3), description: detail)
                    expect(m.stack.data).to(equal([U256(from: 99)]), description: detail)
                    expect(m.pc).to(equal(0), description: detail)
                    expect(handler.blockDifficultyRequests).to(equal(0), description: detail)
                    expect(handler.blockRandomnessRequests).to(equal(1), description: detail)
                }
            }

            it("distinguishes missing, zero and nonzero block randomness through the executor at exactly two gas") {
                let word = U256(l0: 1, l1: 2, h0: 3, h1: 4)
                for fork in HardFork.allCases {
                    let usesDifficulty = beforeParis.contains(fork)
                    for randomness: U256? in [nil, .ZERO, word] {
                        let detail = "fork \(fork), randomness \(String(describing: randomness))"
                        let backend = MockBackend()
                        backend.randomness = randomness.map { H256(from: $0) }
                        let state = MemoryState(backend: backend, hardFork: fork)
                        let executor = Executor(state: state, gasLimit: 2)
                        let m = Machine(data: [], code: [0x44], gasLimit: 2, memoryLimit: 0,
                                        context: TestMachine.defaultContext(), handler: executor, hardFork: fork)

                        m.evalLoop()

                        let expected = usesDifficulty ? U256(from: 999) : randomness
                        if let expected {
                            expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))), description: detail)
                            expect(m.stack.data).to(equal([expected]), description: detail)
                            expect(m.pc).to(equal(1), description: detail)
                        } else {
                            expect(m.machineStatus).to(equal(.Exit(.Fatal(.MissingBlockRandomness))), description: detail)
                            expect(m.stack.data).to(beEmpty(), description: detail)
                            expect(m.pc).to(equal(0), description: detail)
                        }
                        expect(m.gas.remaining).to(equal(0), description: detail)
                        expect(backend.difficultyRequests).to(equal(usesDifficulty ? 1 : 0), description: detail)
                        expect(backend.randomnessRequests).to(equal(usesDifficulty ? 0 : 1), description: detail)
                    }
                }
            }

            it("keeps a missing PREVRANDAO terminal in a static frame after earlier execution") {
                for fork in fromParis {
                    let detail = "fork \(fork)"
                    let handler = StaticHandler()
                    handler.blockRandomnessValue = nil
                    let m = Machine(data: [], code: [Opcode.GAS.rawValue, Opcode.PREVRANDAO.rawValue, Opcode.POP.rawValue],
                                    gasLimit: 10, memoryLimit: 32, context: TestMachine.defaultContext(), handler: handler, hardFork: fork)
                    let resized = m.resizeMemoryAndRecordGas(offset: 0, size: 32)
                    expect(resized).to(beTrue(), description: detail)
                    let write = m.memory.set(offset: 0, value: [0xAB], size: 1)
                    expect(write).to(beSuccess(), description: detail)
                    let memory = m.memory.get(offset: 0, size: 32)
                    m.gas.recordRefund(refund: 5)

                    m.evalLoop()

                    expect(m.machineStatus).to(equal(.Exit(.Fatal(.MissingBlockRandomness))), description: detail)
                    // Supplying the missing value later must not retry the read or execute POP.
                    handler.blockRandomnessValue = .ZERO
                    m.step()
                    m.evalLoop()

                    expect(m.machineStatus).to(equal(.Exit(.Fatal(.MissingBlockRandomness))), description: detail)
                    expect(m.pc).to(equal(1), description: detail)
                    expect(m.stack.data).to(equal([U256(from: 5)]), description: detail)
                    expect(m.memory.get(offset: 0, size: 32)).to(equal(memory), description: detail)
                    expect(m.memory.effectiveLength).to(equal(32), description: detail)
                    expect(m.gas.memoryGas.gasCost).to(equal(3), description: detail)
                    expect(m.gas.remaining).to(equal(3), description: detail)
                    expect(m.gas.refunded).to(equal(5), description: detail)
                    expect(handler.blockDifficultyRequests).to(equal(0), description: detail)
                    expect(handler.blockRandomnessRequests).to(equal(1), description: detail)
                }
            }

            it("preserves the stack and does not query the handler when gas is insufficient") {
                for fork in HardFork.allCases {
                    for budget: UInt64 in [0, 1] {
                        for randomness: H256? in [nil, .ZERO, H256(from: U256(from: 22))] {
                            let detail = "fork \(fork), gas \(budget), randomness \(String(describing: randomness))"
                            let m = TestMachine.machine(opcodes: [.PREVRANDAO], gasLimit: budget, memoryLimit: 32, hardFork: fork)
                            let handler = m.handler as! TestHandler
                            handler.blockRandomnessValue = randomness
                            let push = m.stack.push(value: U256(from: 99))
                            expect(push).to(beSuccess(), description: detail)

                            m.evalLoop()

                            expect(m.machineStatus).to(equal(.Exit(.Error(.OutOfGas))), description: detail)
                            expect(m.stack.data).to(equal([U256(from: 99)]), description: detail)
                            expect(m.gas.remaining).to(equal(budget), description: detail)
                            expect(m.pc).to(equal(0), description: detail)
                            expect(handler.blockDifficultyRequests).to(equal(0), description: detail)
                            expect(handler.blockRandomnessRequests).to(equal(0), description: detail)
                        }
                    }
                }
            }

            // A stack cannot be copied between machines, so each one is filled from the same words.
            func fillStack(_ machine: Machine, with words: [U256]) {
                for word in words {
                    if case let .failure(error) = machine.stack.push(value: word) {
                        fail("Unexpected stack error during setup: \(error)")
                        return
                    }
                }
            }

            it("rejects stack overflow before charging gas or querying the handler") {
                let fullStack = (0 ..< 1024).map { U256(from: UInt64($0)) }
                for fork in HardFork.allCases {
                    for budget: UInt64 in [0, 1, 2, 10] {
                        for randomness: H256? in [nil, .ZERO, H256(from: U256(from: 22))] {
                            let detail = "fork \(fork), gas \(budget), randomness \(String(describing: randomness))"
                            let m = TestMachine.machine(opcodes: [.PREVRANDAO], gasLimit: budget, memoryLimit: 32, hardFork: fork)
                            let handler = m.handler as! TestHandler
                            handler.blockRandomnessValue = randomness
                            fillStack(m, with: fullStack)

                            m.evalLoop()

                            expect(m.machineStatus).to(equal(.Exit(.Error(.StackOverflow))), description: detail)
                            expect(m.stack.data).to(equal(fullStack), description: detail)
                            expect(m.gas.remaining).to(equal(budget), description: detail)
                            expect(m.pc).to(equal(0), description: detail)
                            expect(handler.blockDifficultyRequests).to(equal(0), description: detail)
                            expect(handler.blockRandomnessRequests).to(equal(0), description: detail)
                        }
                    }
                }
            }

            it("leaves the last stack slot free when the host cannot supply PREVRANDAO") {
                let stack = (0 ..< 1023).map { U256(from: UInt64($0)) }
                for fork in fromParis {
                    let detail = "fork \(fork)"
                    let m = TestMachine.machine(opcodes: [.PREVRANDAO], gasLimit: 2, memoryLimit: 0, hardFork: fork)
                    let handler = m.handler as! TestHandler
                    handler.blockRandomnessValue = nil
                    fillStack(m, with: stack)

                    m.evalLoop()

                    expect(m.machineStatus).to(equal(.Exit(.Fatal(.MissingBlockRandomness))), description: detail)
                    expect(m.stack.data).to(equal(stack), description: detail)
                    expect(m.gas.remaining).to(equal(0), description: detail)
                    expect(m.pc).to(equal(0), description: detail)
                    expect(handler.blockDifficultyRequests).to(equal(0), description: detail)
                    expect(handler.blockRandomnessRequests).to(equal(1), description: detail)
                }
            }

            it("fills the last stack slot without changing existing values") {
                let stack = (0 ..< 1023).map { U256(from: UInt64($0)) }
                for (fork, expected) in forkValues {
                    let detail = "fork \(fork)"
                    let m = TestMachine.machine(opcodes: [.PREVRANDAO], gasLimit: 10, memoryLimit: 32, hardFork: fork)
                    fillStack(m, with: stack)
                    let handler = m.handler as! TestHandler

                    m.evalLoop()

                    expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))), description: detail)
                    expect(m.stack.data).to(equal(stack + [expected]), description: detail)
                    expect(m.stack.length).to(equal(m.stack.limit), description: detail)
                    expect(m.gas.remaining).to(equal(8), description: detail)
                    expect(m.pc).to(equal(1), description: detail)
                    expect(handler.blockDifficultyRequests).to(equal(beforeParis.contains(fork) ? 1 : 0), description: detail)
                    expect(handler.blockRandomnessRequests).to(equal(fromParis.contains(fork) ? 1 : 0), description: detail)
                }
            }

            it("returns the difficulty or PREVRANDAO independently of the changing execution gas") {
                for (fork, expected) in forkValues {
                    let detail = "fork \(fork)"
                    let m = TestMachine.machine(opcodes: [.PREVRANDAO, .GAS, .PREVRANDAO], gasLimit: 10, memoryLimit: 32, hardFork: fork)
                    let handler = m.handler as! TestHandler

                    m.evalLoop()

                    expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))), description: detail)
                    expect(m.stack.data).to(equal([expected, U256(from: 6), expected]), description: detail)
                    expect(m.gas.remaining).to(equal(4), description: detail)
                    expect(m.pc).to(equal(3), description: detail)
                    expect(handler.blockDifficultyRequests).to(equal(beforeParis.contains(fork) ? 2 : 0), description: detail)
                    expect(handler.blockRandomnessRequests).to(equal(fromParis.contains(fork) ? 2 : 0), description: detail)
                }
            }

            it("stops before querying the handler when a subsequent instruction runs out of gas") {
                for (fork, expected) in forkValues {
                    let detail = "fork \(fork)"
                    let m = TestMachine.machine(opcodes: [.PREVRANDAO, .PREVRANDAO, .POP], gasLimit: 3, memoryLimit: 32, hardFork: fork)
                    let handler = m.handler as! TestHandler

                    m.evalLoop()

                    expect(m.machineStatus).to(equal(.Exit(.Error(.OutOfGas))), description: detail)
                    expect(m.stack.data).to(equal([expected]), description: detail)
                    expect(m.gas.remaining).to(equal(1), description: detail)
                    expect(m.pc).to(equal(1), description: detail)
                    expect(handler.blockDifficultyRequests).to(equal(beforeParis.contains(fork) ? 1 : 0), description: detail)
                    expect(handler.blockRandomnessRequests).to(equal(fromParis.contains(fork) ? 1 : 0), description: detail)
                }
            }

            it("preserves memory and gas refunds") {
                for (fork, expected) in forkValues {
                    let detail = "fork \(fork)"
                    let m = TestMachine.machine(opcodes: [.PREVRANDAO], gasLimit: 10, memoryLimit: 32, hardFork: fork)
                    let resized = m.resizeMemoryAndRecordGas(offset: 0, size: 32)
                    expect(resized).to(beTrue(), description: detail)
                    let write = m.memory.set(offset: 0, value: [0xAB], size: 1)
                    expect(write).to(beSuccess(), description: detail)
                    m.gas.recordRefund(refund: 5)
                    let memory = m.memory.get(offset: 0, size: 32)

                    m.evalLoop()

                    expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))), description: detail)
                    expect(m.stack.data).to(equal([expected]), description: detail)
                    expect(m.memory.get(offset: 0, size: 32)).to(equal(memory), description: detail)
                    expect(m.memory.effectiveLength).to(equal(32), description: detail)
                    expect(m.gas.memoryGas.numWords).to(equal(1), description: detail)
                    expect(m.gas.memoryGas.gasCost).to(equal(3), description: detail)
                    expect(m.gas.refunded).to(equal(5), description: detail)
                    expect(m.gas.remaining).to(equal(5), description: detail)
                }
            }

            it("is allowed in a static call") {
                for (fork, expected) in forkValues {
                    let detail = "fork \(fork)"
                    let handler = StaticHandler()
                    let m = Machine(data: [], code: [Opcode.PREVRANDAO.rawValue], gasLimit: 2, memoryLimit: 0,
                                    context: TestMachine.defaultContext(), handler: handler, hardFork: fork)
                    expect(handler.isStatic()).to(beTrue(), description: detail)

                    m.evalLoop()

                    expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))), description: detail)
                    expect(m.stack.data).to(equal([expected]), description: detail)
                    expect(m.gas.remaining).to(equal(0), description: detail)
                    expect(handler.blockDifficultyRequests).to(equal(beforeParis.contains(fork) ? 1 : 0), description: detail)
                    expect(handler.blockRandomnessRequests).to(equal(fromParis.contains(fork) ? 1 : 0), description: detail)
                    expect(handler.logs).to(beEmpty(), description: detail)
                }
            }

            #if TRACING
                func makeTrace() -> Trace {
                    let config = Trace.Config(callTrace: false, gasCalculation: true, stackInOut: true, hideUnchanged: false,
                                              hideMemory: false, hideStack: false, hideStorage: false, storageValueAsHex: false, opcodeAsHex: false)
                    return Trace(config: config, context: Trace.Context(address: H160.ZERO))
                }

                it("traces the pushed difficulty or PREVRANDAO and instruction cost") {
                    for (fork, expected) in forkValues {
                        let detail = "fork \(fork)"
                        let m = TestMachine.machine(opcodes: [.PREVRANDAO], gasLimit: 10, memoryLimit: 32, hardFork: fork)
                        m.trace = makeTrace()
                        let push = m.stack.push(value: U256(from: 99))
                        expect(push).to(beSuccess(), description: detail)

                        m.evalLoop()

                        expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))), description: detail)
                        expect(m.trace.beforeEval?.stack?.data).to(equal([U256(from: 99)]), description: detail)
                        expect(m.trace.data.count).to(equal(1), description: detail)
                        expect(m.trace.data.first?.opcode).to(equal(.PREVRANDAO), description: detail)
                        expect(m.trace.data.first?.stack?.data).to(equal([U256(from: 99), expected]), description: detail)
                        expect(m.trace.data.first?.tracedGas?.used).to(equal(2), description: detail)
                        expect(m.trace.data.first?.tracedGas?.remaining).to(equal(8), description: detail)
                        #if TRACE_STACK_INOUT
                            expect(m.trace.data.first?.stackOut).to(beEmpty(), description: detail)
                            expect(m.trace.data.first?.stackIn).to(equal([expected]), description: detail)
                        #endif
                    }
                }

                it("traces the charge for missing randomness without recording a stack change or the next opcode") {
                    for fork in fromParis {
                        let detail = "fork \(fork)"
                        let m = TestMachine.machine(opcodes: [.GAS, .PREVRANDAO, .POP], gasLimit: 10, memoryLimit: 0, hardFork: fork)
                        (m.handler as! TestHandler).blockRandomnessValue = nil
                        m.trace = makeTrace()

                        m.evalLoop()

                        expect(m.machineStatus).to(equal(.Exit(.Fatal(.MissingBlockRandomness))), description: detail)
                        expect(m.trace.data.map(\.opcode)).to(equal([.GAS, .PREVRANDAO]), description: detail)

                        let failure = m.trace.data.last
                        expect(failure?.pc).to(equal(1), description: detail)
                        expect(m.trace.beforeEval?.stack?.data).to(equal([U256(from: 8)]), description: detail)
                        expect(failure?.stack?.data).to(equal([U256(from: 8)]), description: detail)
                        expect(failure?.tracedGas?.used).to(equal(2), description: detail)
                        expect(failure?.tracedGas?.remaining).to(equal(6), description: detail)
                        #if TRACE_STACK_INOUT
                            expect(failure?.stackIn).to(beEmpty(), description: detail)
                            expect(failure?.stackOut).to(beEmpty(), description: detail)
                        #endif
                    }
                }
            #endif
        }
    }
}
