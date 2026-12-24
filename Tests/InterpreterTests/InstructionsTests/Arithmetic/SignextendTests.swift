@testable import Interpreter
import Nimble
import PrimitiveTypes
import Quick

final class InstructionSignextendSpec: QuickSpec {
    static var machine: Machine {
        return TestMachine.machine(opcode: Opcode.SIGNEXTEND, gasLimit: 10)
    }

    override class func spec() {
        describe("Instruction Signextend") {
            it("extends either sign from the selected byte and keeps the lower bytes") {
                let cases: [(index: UInt64, word: U256, result: U256)] = [
                    (0, .init(from: 0x80), .init(from: [0xFFFF_FFFF_FFFF_FF80, .max, .max, .max])),
                    (0, .init(from: [0xFF7F, 2, 3, 4]), .init(from: 0x7F)),
                    (1, .init(from: 0x8012), .init(from: [0xFFFF_FFFF_FFFF_8012, .max, .max, .max])),
                    (1, .init(from: [0xFF_7FAB, 2, 3, 4]), .init(from: 0x7FAB)),
                    (7, .init(from: [0x8000_0000_0000_0001, 2, 3, 4]), .init(from: [0x8000_0000_0000_0001, .max, .max, .max])),
                    (7, .init(from: [0x7FFF_FFFF_FFFF_FFFF, 2, 3, 4]), .init(from: 0x7FFF_FFFF_FFFF_FFFF)),
                    (15, .init(from: [1, 0x8000_0000_0000_0002, 3, 4]), .init(from: [1, 0x8000_0000_0000_0002, .max, .max])),
                    (15, .init(from: [.max, 0x7FFF_FFFF_FFFF_FFFF, 3, 4]), .init(from: [.max, 0x7FFF_FFFF_FFFF_FFFF, 0, 0])),
                    (23, .init(from: [1, 2, 0x8000_0000_0000_0003, 4]), .init(from: [1, 2, 0x8000_0000_0000_0003, .max])),
                    (23, .init(from: [.max, 2, 0x7FFF_FFFF_FFFF_FFFF, 4]), .init(from: [.max, 2, 0x7FFF_FFFF_FFFF_FFFF, 0])),
                    (30, .init(from: [1, 2, 3, 0x0080_0000_0000_0004]), .init(from: [1, 2, 3, 0xFF80_0000_0000_0004])),
                    (30, .init(from: [.max, 2, 3, 0xFF7F_0000_0000_0004]), .init(from: [.max, 2, 3, 0x007F_0000_0000_0004])),
                ]
                for fork in HardFork.allCases {
                    for (index, word, result) in cases {
                        expectBinaryOpcode(.SIGNEXTEND, U256(from: index), word, result: result, gas: 5, fork: fork)
                    }
                }
            }

            it("leaves either sign unchanged for byte 31 and larger full-width indices") {
                let indices: [U256] = [
                    .init(from: 31), .init(from: 32), .init(from: [0, 1, 0, 0]),
                    .init(from: [0, 0, 1, 0]), .init(from: [0, 0, 0, 1]), .MAX,
                ]
                let negative = U256(from: [0x7F, 2, 3, 0x8000_0000_0000_0000])
                let positive = U256(from: [0x80, 2, 3, 0x7FFF_FFFF_FFFF_FFFF])
                for fork in HardFork.allCases {
                    for index in indices {
                        expectBinaryOpcode(.SIGNEXTEND, index, negative, result: negative, gas: 5, fork: fork)
                        expectBinaryOpcode(.SIGNEXTEND, index, positive, result: positive, gas: 5, fork: fork)
                    }
                }
            }

            it("40 sign") {
                let m = Self.machine

                _ = m.stack.push(value: U256(from: 10))
                _ = m.stack.push(value: U256(from: 40))

                m.evalLoop()
                let result = m.stack.peek(indexFromTop: 0)

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256(from: 10)))
                })
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(10 - GasConstant.LOW))
            }

            it("5 sign") {
                let m = Self.machine

                _ = m.stack.push(value: U256(from: [3, 4, 5, 6]))
                _ = m.stack.push(value: U256(from: 5))

                m.evalLoop()
                let result = m.stack.peek(indexFromTop: 0)

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256(from: [3, 0, 0, 0])))
                })
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(10 - GasConstant.LOW))
            }

            it("10 sign") {
                let m = Self.machine

                _ = m.stack.push(value: U256(from: [3, 4, 5, 6]))
                _ = m.stack.push(value: U256(from: 10))

                m.evalLoop()
                let result = m.stack.peek(indexFromTop: 0)

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256(from: [3, 4, 0, 0])))
                })
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(10 - GasConstant.LOW))
            }

            it("20 sign") {
                let m = Self.machine

                _ = m.stack.push(value: U256(from: [3, 4, 5, 6]))
                _ = m.stack.push(value: U256(from: 20))

                m.evalLoop()
                let result = m.stack.peek(indexFromTop: 0)

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256(from: [3, 4, 5, 0])))
                })
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(10 - GasConstant.LOW))
            }

            it("30 sign") {
                let m = Self.machine

                _ = m.stack.push(value: U256(from: [3, 4, 5, 6]))
                _ = m.stack.push(value: U256(from: 30))

                m.evalLoop()
                let result = m.stack.peek(indexFromTop: 0)

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256(from: [3, 4, 5, 6])))
                })
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(10 - GasConstant.LOW))
            }

            it("`signextend(a, b)`, when `b` not in the stack") {
                let m = Self.machine

                _ = m.stack.push(value: U256(from: 1))
                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Error(.StackUnderflow))))
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(10))
            }

            it("signextend with byte position 2 on zero value") {
                let m = Self.machine

                _ = m.stack.push(value: U256(from: 0))
                _ = m.stack.push(value: U256(from: 2))
                m.evalLoop()
                let result = m.stack.peek(indexFromTop: 0)

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256.ZERO))
                })
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(10 - GasConstant.LOW))
            }

            it("with OutOfGas result") {
                let m = TestMachine.machine(opcode: Opcode.SIGNEXTEND, gasLimit: 2)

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
                expect(m2.gas.remaining).to(equal(10 - GasConstant.LOW))
            }
        }
    }
}
