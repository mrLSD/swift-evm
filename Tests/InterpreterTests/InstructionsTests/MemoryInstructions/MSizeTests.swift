@testable import Interpreter
import Nimble
import PrimitiveTypes
import Quick

final class MSizeSpec: QuickSpec {
    override class func spec() {
        describe("Instruction MSIZE") {
            it("with OutOfGas result") {
                let m = TestMachine.machine(opcode: Opcode.MSIZE, gasLimit: 1)

                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Error(.OutOfGas))))
                expect(m.stack.length).to(equal(0))
                expect(m.gas.remaining).to(equal(1))
                expect(m.gas.memoryGas.numWords).to(equal(0))
                expect(m.gas.memoryGas.gasCost).to(equal(0))
            }

            it("reports both words allocated by an unaligned MSTORE without charging expansion again") {
                for fork in HardFork.allCases {
                    let m = TestMachine.machine(opcodes: [.MSTORE, .MSIZE], gasLimit: 11, hardFork: fork)
                    m.stackPush(value: .MAX)
                    m.stackPush(value: U256(from: 31))
                    m.step()
                    expect(m.gas.remaining).to(equal(2), description: "\(fork)")
                    expect(m.memory.effectiveLength).to(equal(64))

                    m.evalLoop()

                    expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))), description: "\(fork)")
                    expect(m.stack.data).to(equal([U256(from: 64)]))
                    expect(m.gas.remaining).to(equal(0))
                    expect(m.gas.memoryGas.numWords).to(equal(2))
                    expect(m.gas.memoryGas.gasCost).to(equal(6))
                }
            }

            it("check stack overflow") {
                let m = TestMachine.machine(opcodes: [.MSTORE, .MSIZE], gasLimit: 11)
                m.stackPush(value: .MAX)
                m.stackPush(value: U256(from: 31))
                m.step()
                expect(m.memory.effectiveLength).to(equal(64))

                for _ in 0 ..< m.stack.limit {
                    _ = m.stack.push(value: U256(from: 5))
                }

                m.evalLoop()
                expect(m.machineStatus).to(equal(.Exit(.Error(.StackOverflow))))
                expect(m.stack.length).to(equal(m.stack.limit))
                expect(m.gas.remaining).to(equal(2))
                expect(m.gas.memoryGas.numWords).to(equal(2))
            }
        }
    }
}
