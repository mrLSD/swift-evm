@testable import Interpreter
import Nimble
import PrimitiveTypes
import Quick

final class InstructionSltSpec: QuickSpec {
    static var machine: Machine {
        return TestMachine.machine(opcode: Opcode.SLT, gasLimit: 10)
    }

    static var machineLowGas: Machine {
        return TestMachine.machine(opcode: Opcode.SLT, gasLimit: 2)
    }

    override class func spec() {
        describe("Instruction SLT") {
            it("compares the signed minimum, minus one, zero and signed maximum in both orders") {
                let minimum = U256(from: [0, 0, 0, 0x8000_0000_0000_0000])
                let minusOne = U256.MAX
                let maximum = U256(from: [.max, .max, .max, 0x7FFF_FFFF_FFFF_FFFF])
                let cases: [(lhs: U256, rhs: U256, result: UInt64)] = [
                    (minimum, minimum, 0), (minimum, minusOne, 1), (minimum, .ZERO, 1), (minimum, maximum, 1),
                    (minusOne, minimum, 0), (minusOne, minusOne, 0), (minusOne, .ZERO, 1), (minusOne, maximum, 1),
                    (.ZERO, minimum, 0), (.ZERO, minusOne, 0), (.ZERO, .ZERO, 0), (.ZERO, maximum, 1),
                    (maximum, minimum, 0), (maximum, minusOne, 0), (maximum, .ZERO, 0), (maximum, maximum, 0),
                ]
                for fork in HardFork.allCases {
                    for (lhs, rhs, result) in cases {
                        expectBinaryOpcode(.SLT, lhs, rhs, result: U256(from: result), gas: 3, fork: fork)
                    }
                }
            }

            it("a < b") {
                let m = Self.machine

                _ = m.stack.push(value: U256(from: 3))
                _ = m.stack.push(value: U256(from: 2))
                m.evalLoop()
                let result = m.stack.peek(indexFromTop: 0)

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256(from: 1)))
                })
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(10 - GasConstant.VERYLOW))
            }

            it("-a < b") {
                let m = Self.machine

                _ = m.stack.push(value: U256(from: 3))
                _ = m.stack.push(value: I256(from: [3, 0, 0, 0], signExtend: true).toU256)
                m.evalLoop()
                let result = m.stack.peek(indexFromTop: 0)

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256(from: 1)))
                })
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(10 - GasConstant.VERYLOW))
            }

            it("a < -b") {
                let m = Self.machine

                _ = m.stack.push(value: I256(from: [3, 0, 0, 0], signExtend: true).toU256)
                _ = m.stack.push(value: U256(from: 2))
                m.evalLoop()
                let result = m.stack.peek(indexFromTop: 0)

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256(from: 0)))
                })
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(10 - GasConstant.VERYLOW))
            }

            it("-a < -b") {
                let m = Self.machine

                _ = m.stack.push(value: I256(from: [3, 0, 0, 0], signExtend: true).toU256)
                _ = m.stack.push(value: I256(from: [5, 0, 0, 0], signExtend: true).toU256)
                m.evalLoop()
                let result = m.stack.peek(indexFromTop: 0)

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256(from: 1)))
                })
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(10 - GasConstant.VERYLOW))
            }

            it("a == b") {
                let m = Self.machine

                _ = m.stack.push(value: U256(from: 3))
                _ = m.stack.push(value: U256(from: 3))
                m.evalLoop()
                let result = m.stack.peek(indexFromTop: 0)

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256(from: 0)))
                })
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(10 - GasConstant.VERYLOW))
            }

            it("a > b") {
                let m = Self.machine

                _ = m.stack.push(value: U256(from: 3))
                _ = m.stack.push(value: U256(from: 5))
                m.evalLoop()
                let result = m.stack.peek(indexFromTop: 0)

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256(from: 0)))
                })
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(10 - GasConstant.VERYLOW))
            }

            it("`a > b`, when `b` not in the stack") {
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
