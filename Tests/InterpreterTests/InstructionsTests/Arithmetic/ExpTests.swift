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
                expect(preSpuriousDragon.last).to(equal(.Tangerine))
                expect(HardFork.allCases.dropFirst(preSpuriousDragon.count).first).to(equal(.SpuriousDragon))
                // 3^257 mod 2^256 distinguishes a full exponent from its low byte even after wrapping.
                let power257 = U256(l0: 0x7631_1d8d_1592_dc03, l1: 0x60e6_119a_160c_77f5,
                                    h0: 0xfc76_c784_1b01_358a, h1: 0x5709_cc28_27ef_fe85)
                let two = U256(from: 2)
                let three = U256(from: 3)
                let cases: [(base: U256, exponent: U256, result: U256, oldCost: UInt64, newCost: UInt64)] = [
                    (.ZERO, .ZERO, U256(from: 1), 10, 10),
                    (.ZERO, U256(from: 1), .ZERO, 20, 60),
                    (U256(from: 256), two, U256(from: 65_536), 20, 60),
                    (three, U256(from: 5), U256(from: 243), 20, 60),
                    (U256(from: 7), U256(from: 13), U256(from: 96_889_010_407), 20, 60),
                    // Squaring 1 + 2^192 retains the cross term 2^193 after wrapping.
                    (U256(from: [1, 0, 0, 1]), two, U256(from: [1, 0, 0, 2]), 20, 60),
                    (two, U256(from: 0xff), U256(l0: 0, l1: 0, h0: 0, h1: 0x8000_0000_0000_0000), 20, 60),
                    (two, U256(from: 0x100), .ZERO, 30, 110),
                    (three, U256(from: 257), power257, 30, 110),
                    (two, U256(from: 0xffff), .ZERO, 30, 110),
                    (two, U256(from: 0x10000), .ZERO, 40, 160),
                    // Each exponent sets a single bit in a higher limb. Truncation would produce 3^0.
                    (three, U256(l0: 0, l1: 1, h0: 0, h1: 0),
                     U256(l0: 1, l1: 0xaac7_7ae3_2292_e8f4, h0: 0xd6c4_c953_7a10_2fce, h1: 0xc2ee_4df1_2b16_bb31), 100, 460),
                    (three, U256(l0: 0, l1: 0, h0: 1, h1: 0),
                     U256(l0: 1, l1: 0, h0: 0xaac7_7ae3_2292_e8f4, h1: 0x8b7a_43df_ccea_9b86), 180, 860),
                    (three, U256(l0: 0, l1: 0, h0: 0, h1: 1),
                     U256(l0: 1, l1: 0, h0: 0, h1: 0xaac7_7ae3_2292_e8f4), 260, 1260),
                    (three, .MAX, U256(l0: 0xaaaa_aaaa_aaaa_aaab, l1: 0xaaaa_aaaa_aaaa_aaaa,
                                       h0: 0xaaaa_aaaa_aaaa_aaaa, h1: 0xaaaa_aaaa_aaaa_aaaa), 330, 1610),
                ]
                for fork in HardFork.allCases {
                    for example in cases {
                        let cost = preSpuriousDragon.contains(fork) ? example.oldCost : example.newCost
                        let m = TestMachine.machine(opcodes: [.EXP], gasLimit: cost, memoryLimit: 0, hardFork: fork)
                        m.stackPush(value: example.exponent)
                        m.stackPush(value: example.base)

                        m.evalLoop()

                        let input = "\(example.base) ^ \(example.exponent) on \(fork)"
                        expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))), description: input)
                        expect(m.stack.data).to(equal([example.result]), description: input)
                        expect(m.gas.remaining).to(equal(0), description: input)

                        let short = TestMachine.machine(opcodes: [.EXP], gasLimit: cost - 1, memoryLimit: 0, hardFork: fork)
                        short.stackPush(value: example.exponent)
                        short.stackPush(value: example.base)
                        short.evalLoop()

                        expect(short.machineStatus).to(equal(.Exit(.Error(.OutOfGas))), description: input)
                        expect(short.stack.data).to(equal([example.exponent, example.base]), description: input)
                        expect(short.gas.remaining).to(equal(cost - 1), description: input)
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
