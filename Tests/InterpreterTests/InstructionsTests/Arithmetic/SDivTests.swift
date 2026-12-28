@testable import Interpreter
import Nimble
import PrimitiveTypes
import Quick

final class InstructionSDivSpec: QuickSpec {
    static var machine: Machine {
        return TestMachine.machine(opcode: Opcode.SDIV, gasLimit: 10)
    }

    override class func spec() {
        describe("Instruction SDiv") {
            it("preserves a negative dividend when dividing by one") {
                let m = Self.machine
                let minusSix = U256(from: [.max - 5, .max, .max, .max])
                _ = m.stack.push(value: U256(from: 1))
                _ = m.stack.push(value: minusSix)
                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(m.stack.peek(indexFromTop: 0)).to(beSuccess(minusSix))
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(10 - GasConstant.LOW))
            }

            it("preserves quotient signs when word division carries the high remainder bit") {
                for negativeDividend in [false, true] {
                    for negativeDivisor in [false, true] {
                        let m = Self.machine
                        let dividend = negativeDividend
                            ? U256(from: [0, 0x8000000000000000, .max, .max])
                            : U256(from: [0, 0x8000000000000000, 0, 0])
                        let divisor = negativeDivisor
                            ? U256(from: [1, .max, .max, .max])
                            : U256(from: UInt64.max)
                        let expected = negativeDividend != negativeDivisor
                            ? U256(from: [0x8000000000000000, .max, .max, .max])
                            : U256(from: 0x8000000000000000)

                        _ = m.stack.push(value: divisor)
                        _ = m.stack.push(value: dividend)
                        m.evalLoop()

                        expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                        expect(m.stack.peek(indexFromTop: 0)).to(beSuccess(expected), description: "negative dividend \(negativeDividend), negative divisor \(negativeDivisor)")
                        expect(m.stack.length).to(equal(1))
                        expect(m.gas.remaining).to(equal(10 - GasConstant.LOW))
                    }
                }
            }

            it("5/2") {
                let m = Self.machine

                _ = m.stack.push(value: U256(from: 2))
                _ = m.stack.push(value: U256(from: 5))
                m.evalLoop()
                let result = m.stack.peek(indexFromTop: 0)

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256(from: 2)))
                })
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(10 - GasConstant.LOW))
            }

            it("7/-2") {
                let m = Self.machine

                _ = m.stack.push(value: I256(from: [2, 0, 0, 0], signExtend: true).toU256)
                _ = m.stack.push(value: U256(from: 7))
                m.evalLoop()
                let result = m.stack.peek(indexFromTop: 0)

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(I256(from: [3, 0, 0, 0], signExtend: true).toU256))
                })
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(10 - GasConstant.LOW))
            }

            it("7 / 0 = 0") {
                let m = Self.machine

                _ = m.stack.push(value: U256.ZERO)
                _ = m.stack.push(value: U256(from: 7))

                m.evalLoop()
                let result = m.stack.peek(indexFromTop: 0)

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256.ZERO))
                })
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(10 - GasConstant.LOW))
            }

            it("-7 / 0 = 0") {
                let m = Self.machine

                _ = m.stack.push(value: U256.ZERO)
                _ = m.stack.push(value: I256(from: [7, 0, 0, 0], signExtend: true).toU256)
                m.evalLoop()
                let result = m.stack.peek(indexFromTop: 0)

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256.ZERO))
                })
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(10 - GasConstant.LOW))
            }

            it("`a/b`, when `b` not in the stack") {
                let m = Self.machine

                _ = m.stack.push(value: U256(from: 1))
                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Error(.StackUnderflow))))
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(10))
            }

            it("max-1 values composition") {
                let m = Self.machine

                // 1. Divisor (Denominator): Pushed first (Bottom of stack).
                // Value: [max-1, max-1, max-1, max-1].
                // In SDIV (Two's Complement), this is a NEGATIVE number with a HUGE magnitude (~2^192).
                // NOTE: This is NOT -2. (-2 would be [max-1, max, max, max]).
                _ = m.stack.push(value: U256(from: [UInt64.max - 1, UInt64.max - 1, UInt64.max - 1, UInt64.max - 1]))

                // 2. Dividend (Numerator): Pushed second (Top of stack).
                // Value: [max-1, 0, 0, 0].
                // This is a POSITIVE number with magnitude ~2^64.
                _ = m.stack.push(value: U256(from: [UInt64.max - 1, 0, 0, 0]))

                m.evalLoop()
                let result = m.stack.peek(indexFromTop: 0)

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(result).to(beSuccess { value in
                    // Since |Dividend| (~2^64) < |Divisor| (~2^192), the result is 0.
                    expect(value).to(equal(U256.ZERO))
                })
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(10 - GasConstant.LOW))
            }

            it("divides large positive by -2 (SDIV)") {
                let m = Self.machine

                // op2 = -2 = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFE
                _ = m.stack.push(value: U256(from: [UInt64.max - 1, UInt64.max, UInt64.max, UInt64.max]))

                // op1 = 2^64 - 2
                _ = m.stack.push(value: U256(from: [UInt64.max - 1, 0, 0, 0]))

                m.evalLoop()
                let result = m.stack.peek(indexFromTop: 0)

                let expectedLow: UInt64 = 0x8000000000000001
                let expectedHigh = UInt64.max
                let expectedValue = U256(from: [expectedLow, expectedHigh, expectedHigh, expectedHigh])

                expect(result).to(beSuccess { value in
                    expect(value).to(equal(expectedValue))
                })
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(10 - GasConstant.LOW))
            }

            it("returns zero when dividend is smaller than divisor (SDIV)") {
                let m = Self.machine

                _ = m.stack.push(value: U256(from: 20))
                _ = m.stack.push(value: U256(from: 10))

                m.evalLoop()
                let result = m.stack.peek(indexFromTop: 0)

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256.ZERO))
                })
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(10 - GasConstant.LOW))
            }

            it("handles zero and the signed minimum in either operand at the gas boundary") {
                let minimum = U256(l0: 0, l1: 0, h0: 0, h1: 0x8000_0000_0000_0000)
                let cases: [(dividend: U256, divisor: U256, quotient: U256)] = [
                    (.ZERO, U256(from: 5), .ZERO),
                    (U256(from: 5), .ZERO, .ZERO),
                    (minimum, .MAX, minimum),
                    (minimum, U256(from: 2), U256(l0: 0, l1: 0, h0: 0, h1: 0xC000_0000_0000_0000)),
                    (minimum, minimum, U256(from: 1)),
                ]
                for fork in HardFork.allCases {
                    for example in cases {
                        let m = TestMachine.machine(opcodes: [.SDIV], gasLimit: 5, memoryLimit: 0, hardFork: fork)
                        m.stackPush(value: example.divisor)
                        m.stackPush(value: example.dividend)
                        let detail = "\(example.dividend) / \(example.divisor) on \(fork)"

                        m.evalLoop()

                        expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))), description: detail)
                        expect(m.stack.data).to(equal([example.quotient]), description: detail)
                        expect(m.gas.remaining).to(equal(0), description: detail)

                        let short = TestMachine.machine(opcodes: [.SDIV], gasLimit: 4, memoryLimit: 0, hardFork: fork)
                        short.stackPush(value: example.divisor)
                        short.stackPush(value: example.dividend)
                        short.evalLoop()

                        expect(short.machineStatus).to(equal(.Exit(.Error(.OutOfGas))), description: detail)
                        expect(short.stack.data).to(equal([example.divisor, example.dividend]), description: detail)
                        expect(short.gas.remaining).to(equal(4), description: detail)
                    }
                }
            }

            it("with OutOfGas result") {
                let m = TestMachine.machine(opcode: Opcode.SDIV, gasLimit: 2)

                _ = m.stack.push(value: U256(from: 5))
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
