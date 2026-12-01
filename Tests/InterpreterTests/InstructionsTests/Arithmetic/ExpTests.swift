@testable import Interpreter
import Nimble
import PrimitiveTypes
import Quick

final class InstructionExpSpec: QuickSpec {
    static var machine: Machine {
        return TestMachine.machine(opcode: Opcode.EXP, gasLimit: 75)
    }

    override class func spec() {
        describe("Instruction Exp") {
            it("2 exp 3 without hard fork") {
                let m = Self.machine

                _ = m.stack.push(value: U256(from: 3))
                _ = m.stack.push(value: U256(from: 2))

                m.evalLoop()
                let result = m.stack.peek(indexFromTop: 0)

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256(from: 8)))
                })
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(15))
            }

            it("2 exp 3 for Tangerine hard fork") {
                let m = TestMachine.machine(opcodes: [Opcode.EXP], gasLimit: 75, memoryLimit: 1024, hardFork: .Tangerine)

                _ = m.stack.push(value: U256(from: 3))
                _ = m.stack.push(value: U256(from: 2))

                m.evalLoop()
                let result = m.stack.peek(indexFromTop: 0)

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256(from: 8)))
                })
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(55))
            }

            it("reprices each exponent byte at Spurious Dragon") {
                let preSpuriousDragon = HardFork.allCases.prefix(while: { $0 != .SpuriousDragon })
                let cases: [(base: UInt64, exponent: UInt64, result: UInt64, oldCost: UInt64, newCost: UInt64)] = [
                    (256, 2, 65_536, 20, 60),
                    (2, 256, 0, 30, 110),
                ]
                for fork in HardFork.allCases {
                    for example in cases {
                        let cost = preSpuriousDragon.contains(fork) ? example.oldCost : example.newCost
                        let m = TestMachine.machine(opcodes: [.EXP], gasLimit: cost, memoryLimit: 0, hardFork: fork)
                        m.stackPush(value: U256(from: example.exponent))
                        m.stackPush(value: U256(from: example.base))

                        m.evalLoop()

                        let input = "\(example.base) ^ \(example.exponent) on \(fork)"
                        expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))), description: input)
                        expect(m.stack.data).to(equal([U256(from: example.result)]), description: input)
                        expect(m.gas.remaining).to(equal(0), description: input)
                    }
                }
            }

            it("2 exp MAX") {
                let m = Self.machine

                _ = m.stack.push(value: U256.MAX)
                _ = m.stack.push(value: U256(from: 2))

                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Error(.OutOfGas))))
                expect(m.stack.length).to(equal(2))
                expect(m.gas.remaining).to(equal(75))
            }

            it("`a exp b`, when `b` not in the stack") {
                let m = Self.machine

                _ = m.stack.push(value: U256(from: 1))
                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Error(.StackUnderflow))))
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(75))
            }

            it("(a exp 0)") {
                let m = Self.machine

                _ = m.stack.push(value: U256(from: 0))
                _ = m.stack.push(value: U256(from: 2))
                m.evalLoop()
                let result = m.stack.peek(indexFromTop: 0)

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256(from: 1)))
                })
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(65))
            }

            it("Exp with OutOfGas result") {
                let m = TestMachine.machine(opcode: Opcode.EXP, gasLimit: 2)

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
                expect(m.gas.remaining).to(equal(75))

                let m1 = Self.machine
                _ = m1.stack.push(value: U256(from: 5))
                m1.evalLoop()
                expect(m1.machineStatus).to(equal(.Exit(.Error(.StackUnderflow))))
                expect(m1.stack.length).to(equal(1))
                expect(m1.gas.remaining).to(equal(75))

                let m2 = Self.machine
                _ = m2.stack.push(value: U256(from: 2))
                _ = m2.stack.push(value: U256(from: 2))
                m2.evalLoop()
                expect(m2.machineStatus).to(equal(.Exit(.Success(.Stop))))
                expect(m2.stack.length).to(equal(1))
                expect(m2.gas.remaining).to(equal(15))
            }
        }
    }
}
