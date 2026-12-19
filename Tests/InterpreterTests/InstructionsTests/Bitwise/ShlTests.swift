@testable import Interpreter
import Nimble
import PrimitiveTypes
import Quick

final class InstructionShlSpec: QuickSpec {
    static var machine: Machine {
        return TestMachine.machine(opcode: Opcode.SHL, gasLimit: 10)
    }

    static var machineLowGas: Machine {
        return TestMachine.machine(opcode: Opcode.SHL, gasLimit: 2)
    }

    override class func spec() {
        describe("Instruction SHL") {
            it("activates at Constantinople across all supported forks") {
                for fork in HardFork.allCases {
                    let m = TestMachine.machine(opcodes: [.SHL], gasLimit: 10, memoryLimit: 32, hardFork: fork)
                    m.stackPush(value: U256(from: 3))
                    m.stackPush(value: U256(from: 1))

                    m.evalLoop()

                    if fork.rawValue < HardFork.Constantinople.rawValue {
                        expect(m.machineStatus).to(equal(.Exit(.Error(.HardForkNotActive))), description: "fork=\(fork)")
                        expect(m.gas.remaining).to(equal(10))
                        expect(m.stack.length).to(equal(2))
                    } else {
                        expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))), description: "fork=\(fork)")
                        expect(m.gas.remaining).to(equal(7))
                        expect(m.stack.length).to(equal(1))
                        expect(m.stackPop()).to(equal(U256(from: 6)))
                    }
                }
            }

            it("checks activation before stack and gas requirements") {
                let m = TestMachine.machine(opcodes: [.SHL], gasLimit: 0, memoryLimit: 32, hardFork: .Byzantium)

                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Error(.HardForkNotActive))))
                expect(m.gas.remaining).to(equal(0))
                expect(m.stack.length).to(equal(0))
            }

            it("shifts left across limb boundaries and discards bits beyond the word") {
                let highBit: UInt64 = 0x8000_0000_0000_0000
                let one = U256(from: 1)
                let signBit = U256(from: [0, 0, 0, highBit])
                let cases: [(shift: U256, fromOne: U256, fromMax: U256, fromSignBit: U256)] = [
                    (.ZERO, one, .MAX, signBit),
                    (one, .init(from: 2), .init(from: [0xFFFF_FFFF_FFFF_FFFE, .max, .max, .max]), .ZERO),
                    (.init(from: 63), .init(from: highBit), .init(from: [highBit, .max, .max, .max]), .ZERO),
                    (.init(from: 64), .init(from: [0, 1, 0, 0]), .init(from: [0, .max, .max, .max]), .ZERO),
                    (.init(from: 65), .init(from: [0, 2, 0, 0]), .init(from: [0, 0xFFFF_FFFF_FFFF_FFFE, .max, .max]), .ZERO),
                    (.init(from: 127), .init(from: [0, highBit, 0, 0]), .init(from: [0, highBit, .max, .max]), .ZERO),
                    (.init(from: 128), .init(from: [0, 0, 1, 0]), .init(from: [0, 0, .max, .max]), .ZERO),
                    (.init(from: 129), .init(from: [0, 0, 2, 0]), .init(from: [0, 0, 0xFFFF_FFFF_FFFF_FFFE, .max]), .ZERO),
                    (.init(from: 191), .init(from: [0, 0, highBit, 0]), .init(from: [0, 0, highBit, .max]), .ZERO),
                    (.init(from: 192), .init(from: [0, 0, 0, 1]), .init(from: [0, 0, 0, .max]), .ZERO),
                    (.init(from: 193), .init(from: [0, 0, 0, 2]), .init(from: [0, 0, 0, 0xFFFF_FFFF_FFFF_FFFE]), .ZERO),
                    (.init(from: 255), signBit, signBit, .ZERO),
                    (.init(from: 256), .ZERO, .ZERO, .ZERO),
                    (.init(from: [0, 1, 0, 0]), .ZERO, .ZERO, .ZERO),
                    (.init(from: [0, 0, 1, 0]), .ZERO, .ZERO, .ZERO),
                    (.init(from: [0, 0, 0, 1]), .ZERO, .ZERO, .ZERO),
                    (.MAX, .ZERO, .ZERO, .ZERO),
                ]
                let forks = HardFork.allCases.drop(while: { $0 != .Constantinople })
                expect(forks.first).to(equal(.Constantinople))
                for fork in forks {
                    for row in cases {
                        expectBinaryOpcode(.SHL, row.shift, one, result: row.fromOne, gas: 3, fork: fork)
                        expectBinaryOpcode(.SHL, row.shift, .MAX, result: row.fromMax, gas: 3, fork: fork)
                        expectBinaryOpcode(.SHL, row.shift, signBit, result: row.fromSignBit, gas: 3, fork: fork)
                    }
                }
            }

            it("a << b") {
                let m = Self.machine

                let expectedValue: UInt64 = 5 << 3
                expect(expectedValue).to(equal(40))

                _ = m.stack.push(value: U256(from: 5))
                _ = m.stack.push(value: U256(from: 3))
                m.evalLoop()
                let result = m.stack.peek(indexFromTop: 0)

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256(from: expectedValue)))
                })
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(10 - GasConstant.VERYLOW))
            }

            it("0 << b") {
                let m = Self.machine

                _ = m.stack.push(value: U256(from: 0))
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

            it("a << 256") {
                let m = Self.machine

                _ = m.stack.push(value: U256.MAX)
                _ = m.stack.push(value: U256(from: 256))
                m.evalLoop()
                let result = m.stack.peek(indexFromTop: 0)

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256(from: 0)))
                })
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(10 - GasConstant.VERYLOW))
            }

            it("`a << b`, when `b` not in the stack") {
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
