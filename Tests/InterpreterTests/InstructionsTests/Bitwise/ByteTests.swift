@testable import Interpreter
import Nimble
import PrimitiveTypes
import Quick

final class InstructionByteSpec: QuickSpec {
    static var machine: Machine {
        return TestMachine.machine(opcode: Opcode.BYTE, gasLimit: 10)
    }

    static var machineLowGas: Machine {
        return TestMachine.machine(opcode: Opcode.BYTE, gasLimit: 2)
    }

    override class func spec() {
        describe("Instruction BYTE") {
            it("BYTE(a, 0)") {
                let m = Self.machine

                _ = m.stack.push(value: U256(from: 6))
                _ = m.stack.push(value: U256(from: 0))
                m.evalLoop()
                let result = m.stack.peek(indexFromTop: 0)

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256(from: 0)))
                })
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(10 - GasConstant.VERYLOW))
            }

            it("reads every byte from the most significant end and checks the full index") {
                // All 32 bytes are distinct. The 0x45 at index 18 exercises bit 6 with bit 7 clear.
                let word = U256(from: [
                    0x999A_9B9C_9D9E_9FA0, 0x9192_4594_9596_9798,
                    0x898A_8B8C_8D8E_8F90, 0x8182_8384_8586_8788,
                ])
                let bytes: [UInt64] = [
                    0x81, 0x82, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88,
                    0x89, 0x8A, 0x8B, 0x8C, 0x8D, 0x8E, 0x8F, 0x90,
                    0x91, 0x92, 0x45, 0x94, 0x95, 0x96, 0x97, 0x98,
                    0x99, 0x9A, 0x9B, 0x9C, 0x9D, 0x9E, 0x9F, 0xA0,
                ]
                let outOfRange: [U256] = [
                    .init(from: 32), .init(from: [0, 1, 0, 0]), .init(from: [0, 0, 1, 0]), .init(from: [0, 0, 0, 1]), .MAX,
                ]
                for fork in HardFork.allCases {
                    for (index, byte) in bytes.enumerated() {
                        expectBinaryOpcode(.BYTE, U256(from: UInt64(index)), word, result: U256(from: byte), gas: 3, fork: fork)
                    }

                    for index in outOfRange {
                        expectBinaryOpcode(.BYTE, index, word, result: .ZERO, gas: 3, fork: fork)
                    }
                }
            }

            it("`BYTE(a, b)`, when `b` not in the stack") {
                let m = Self.machine

                _ = m.stack.push(value: U256(from: 2))
                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Error(.StackUnderflow))))
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(10))
            }

            it("with OutOfGas result") {
                let m = Self.machineLowGas

                _ = m.stack.push(value: U256(from: 1))
                _ = m.stack.push(value: U256(from: 2))
                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Error(.OutOfGas))))
                expect(m.stack.length).to(equal(2))
                expect(m.gas.remaining).to(equal(2))
            }

            it("check stack") {
                let m = Self.machine
                m.evalLoop()
                expect(m.machineStatus).to(equal(.Exit(.Error(.StackUnderflow))))
                expect(m.stack.length).to(equal(0))
                expect(m.gas.remaining).to(equal(10))

                let m1 = Self.machine
                _ = m1.stack.push(value: U256(from: 5))
                m1.evalLoop()
                expect(m1.machineStatus).to(equal(.Exit(.Error(.StackUnderflow))))
                expect(m1.stack.length).to(equal(1))
                expect(m1.gas.remaining).to(equal(10))

                let m2 = Self.machine
                _ = m2.stack.push(value: U256(from: 2))
                _ = m2.stack.push(value: U256(from: 2))
                m2.evalLoop()
                expect(m2.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(m2.stack.length).to(equal(1))
                expect(m2.gas.remaining).to(equal(10 - GasConstant.VERYLOW))
            }
        }
    }
}
