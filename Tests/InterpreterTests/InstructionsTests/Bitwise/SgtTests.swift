@testable import Interpreter
import Nimble
import PrimitiveTypes
import Quick

final class InstructionSgtSpec: QuickSpec {
    static var machine: Machine {
        return TestMachine.machine(opcode: Opcode.SGT, gasLimit: 10)
    }

    static var machineLowGas: Machine {
        return TestMachine.machine(opcode: Opcode.SGT, gasLimit: 2)
    }

    override class func spec() {
        describe("Instruction SGT") {
            it("compares the signed minimum, minus one, zero and signed maximum in both orders") {
                let minimum = U256(from: [0, 0, 0, 0x8000_0000_0000_0000])
                let minusOne = U256.MAX
                let maximum = U256(from: [.max, .max, .max, 0x7FFF_FFFF_FFFF_FFFF])
                let cases: [(lhs: U256, rhs: U256, result: UInt64)] = [
                    (minimum, minimum, 0), (minimum, minusOne, 0), (minimum, .ZERO, 0), (minimum, maximum, 0),
                    (minusOne, minimum, 1), (minusOne, minusOne, 0), (minusOne, .ZERO, 0), (minusOne, maximum, 0),
                    (.ZERO, minimum, 1), (.ZERO, minusOne, 1), (.ZERO, .ZERO, 0), (.ZERO, maximum, 0),
                    (maximum, minimum, 1), (maximum, minusOne, 1), (maximum, .ZERO, 1), (maximum, maximum, 0),
                ]
                for fork in HardFork.allCases {
                    for (lhs, rhs, result) in cases {
                        expectBinaryOpcode(.SGT, lhs, rhs, result: U256(from: result), gas: 3, fork: fork)
                    }
                }
            }

            it("3 > 2") {
                let m = Self.machine

                _ = m.stack.push(value: U256(from: 2))
                _ = m.stack.push(value: U256(from: 3))
                m.evalLoop()
                let result = m.stack.peek(indexFromTop: 0)

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256(from: 1)))
                })
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(10 - GasConstant.VERYLOW))
            }

            it("a > -b") {
                let m = Self.machine

                _ = m.stack.push(value: I256(from: [3, 0, 0, 0], signExtend: true).toU256)
                _ = m.stack.push(value: U256(from: 3))
                m.evalLoop()
                let result = m.stack.peek(indexFromTop: 0)

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256(from: 1)))
                })
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(10 - GasConstant.VERYLOW))
            }

            it("-a > b") {
                let m = Self.machine

                _ = m.stack.push(value: U256(from: 3))
                _ = m.stack.push(value: I256(from: [2, 0, 0, 0], signExtend: true).toU256)
                m.evalLoop()
                let result = m.stack.peek(indexFromTop: 0)

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256(from: 0)))
                })
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(10 - GasConstant.VERYLOW))
            }

            it("-a > -b") {
                let m = Self.machine

                _ = m.stack.push(value: I256(from: [5, 0, 0, 0], signExtend: true).toU256)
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

            it("5 > 3") {
                let m = Self.machine

                _ = m.stack.push(value: U256(from: 3))
                _ = m.stack.push(value: U256(from: 5))
                m.evalLoop()
                let result = m.stack.peek(indexFromTop: 0)

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256(from: 1)))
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
