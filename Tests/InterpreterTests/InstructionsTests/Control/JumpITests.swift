@testable import Interpreter
import Nimble
import PrimitiveTypes
import Quick

final class InstructionJumpiSpec: QuickSpec {
    override class func spec() {
        describe("Instruction JUMPI") {
            it("Correct JUMPI") {
                let m = TestMachine.machine(rawCode: [Opcode.PUSH1.rawValue, 0x1, Opcode.PUSH1.rawValue, 0x6, Opcode.JUMPI.rawValue, Opcode.PC.rawValue, Opcode.JUMPDEST.rawValue], gasLimit: 20)

                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(m.pc).to(equal(7))
                expect(m.stack.length).to(equal(0))
                expect(m.gas.remaining).to(equal(3))
            }

            it("takes the jump for nonzero conditions across the full word") {
                let conditions: [U256] = [U256(from: 2), U256(from: [0, 0, 0, 1 << 63]), .MAX]
                for fork in HardFork.allCases {
                    for condition in conditions {
                        let m = TestMachine.machine(opcodes: [.JUMPI, .STOP, .JUMPDEST, .PC], gasLimit: 20, hardFork: fork)
                        m.stackPush(value: condition)
                        m.stackPush(value: U256(from: 2))
                        let detail = "fork=\(fork), condition=\(condition)"

                        m.evalLoop()

                        expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))), description: detail)
                        expect(m.pc).to(equal(4), description: detail)
                        expect(m.stack.data).to(equal([U256(from: 3)]), description: detail)
                        expect(m.gas.remaining).to(equal(7), description: detail)
                    }
                }
            }

            it("falls through on zero even when the target is an in-bounds STOP") {
                for fork in HardFork.allCases {
                    let m = TestMachine.machine(opcodes: [.JUMPI, .PC, .STOP], gasLimit: 20, hardFork: fork)
                    m.stackPush(value: .ZERO)
                    m.stackPush(value: U256(from: 2))

                    m.evalLoop()

                    expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))), description: "fork=\(fork)")
                    expect(m.pc).to(equal(2))
                    expect(m.stack.data).to(equal([U256(from: 1)]))
                    expect(m.gas.remaining).to(equal(8))
                }
            }

            it("zero value") {
                let m = TestMachine.machine(rawCode: [Opcode.PUSH1.rawValue, 0x0, Opcode.PUSH1.rawValue, 0x6, Opcode.JUMPI.rawValue, Opcode.JUMPDEST.rawValue, Opcode.JUMPDEST.rawValue, Opcode.JUMPDEST.rawValue], gasLimit: 21)

                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(m.pc).to(equal(8))
                expect(m.stack.length).to(equal(0))
                expect(m.gas.remaining).to(equal(2))
            }

            it("Invalid JUMPI to PUSH1 range") {
                let m = TestMachine.machine(rawCode: [Opcode.PUSH1.rawValue, 0x1, Opcode.PUSH1.rawValue, 0x3, Opcode.JUMPI.rawValue, Opcode.PC.rawValue, Opcode.JUMPDEST.rawValue], gasLimit: 20)

                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Error(.InvalidJump))))
                expect(m.pc).to(equal(4))
                expect(m.stack.length).to(equal(0))
                expect(m.gas.remaining).to(equal(4))
            }

            it("rejects a JUMPDEST byte used as PUSH1 data when the jump is taken") {
                // Offset 2 contains 0x5b, but only offset 3 starts a JUMPDEST instruction.
                for fork in HardFork.allCases {
                    let m = TestMachine.machine(opcodes: [.JUMPI, .PUSH1, .JUMPDEST, .JUMPDEST], gasLimit: 20, hardFork: fork)
                    m.stackPush(value: U256(from: 1))
                    m.stackPush(value: U256(from: 2))

                    m.evalLoop()

                    let detail = "fork \(fork)"
                    expect(m.machineStatus).to(equal(.Exit(.Error(.InvalidJump))), description: detail)
                    expect(m.pc).to(equal(0), description: detail)
                    expect(m.stack.length).to(equal(0), description: detail)
                    expect(m.gas.remaining).to(equal(10), description: detail)
                }
            }

            it("Invalid JUMPI to non JUMPDEST opcode") {
                let m = TestMachine.machine(rawCode: [Opcode.PUSH1.rawValue, 0x1, Opcode.PUSH1.rawValue, 0x4, Opcode.JUMPI.rawValue, Opcode.PC.rawValue, Opcode.JUMPDEST.rawValue], gasLimit: 20)

                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Error(.InvalidJump))))
                expect(m.pc).to(equal(4))
                expect(m.stack.length).to(equal(0))
                expect(m.gas.remaining).to(equal(4))
            }

            it("JUMPDEST too large") {
                let m = TestMachine.machine(rawCode: [Opcode.PUSH1.rawValue, 0x1, Opcode.PUSH8.rawValue, 0x80, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, Opcode.JUMPI.rawValue, Opcode.PC.rawValue, Opcode.JUMPDEST.rawValue], gasLimit: 20)

                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Error(.InvalidJump))))
                expect(m.pc).to(equal(11))
                expect(m.stack.length).to(equal(0))
                expect(m.gas.remaining).to(equal(4))
            }

            it("with OutOfGas result") {
                let m = TestMachine.machine(rawCode: [Opcode.PUSH1.rawValue, 0x1, Opcode.PUSH1.rawValue, 0x6, Opcode.JUMPI.rawValue], gasLimit: 7)

                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Error(.OutOfGas))))
                expect(m.stack.length).to(equal(2))
                expect(m.gas.remaining).to(equal(1))
            }

            it("with OutOfGas result for JUMPDEST") {
                let m = TestMachine.machine(rawCode: [Opcode.PUSH1.rawValue, 0x1, Opcode.PUSH1.rawValue, 0x6, Opcode.JUMPI.rawValue, Opcode.PC.rawValue, Opcode.JUMPDEST.rawValue], gasLimit: 16)

                m.evalLoop()

                expect(m.pc).to(equal(6))
                expect(m.machineStatus).to(equal(.Exit(.Error(.OutOfGas))))
                expect(m.stack.length).to(equal(0))
                expect(m.gas.remaining).to(equal(0))
            }

            it("check stack underflow for partly empty stack") {
                let m = TestMachine.machine(opcode: Opcode.JUMPI, gasLimit: 10)

                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Error(.StackUnderflow))))
                expect(m.stack.length).to(equal(0))
                expect(m.gas.remaining).to(equal(10))
            }

            it("check stack underflow for empty stack - empty target") {
                let m = TestMachine.machine(rawCode: [Opcode.PUSH1.rawValue, 0x1, Opcode.JUMPI.rawValue, Opcode.PC.rawValue, Opcode.JUMPDEST.rawValue], gasLimit: 20)

                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Error(.StackUnderflow))))
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(17))
            }
        }
    }
}
