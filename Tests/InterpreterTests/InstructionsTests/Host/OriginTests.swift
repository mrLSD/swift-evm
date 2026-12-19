@testable import Interpreter
import Nimble
import PrimitiveTypes
import Quick

final class InstructionOriginSpec: QuickSpec {
    override class func spec() {
        describe("Instruction ORIGIN") {
            it("with OutOfGas result") {
                let m = TestMachine.machine(opcode: Opcode.ORIGIN, gasLimit: 1)

                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Error(.OutOfGas))))
                expect(m.stack.length).to(equal(0))
                expect(m.gas.remaining).to(equal(1))
            }

            it("check stack overflow") {
                let m = TestMachine.machine(opcode: Opcode.ORIGIN, gasLimit: 10)
                for _ in 0 ..< m.stack.limit {
                    _ = m.stack.push(value: U256(from: 5))
                }

                m.evalLoop()
                expect(m.machineStatus).to(equal(.Exit(.Error(.StackOverflow))))
                expect(m.stack.length).to(equal(m.stack.limit))
                expect(m.gas.remaining).to(equal(10))
            }

            it("zero-extends the transaction origin independently of the caller and target") {
                let context = Machine.Context(targetAddress: TestHandler.address3,
                                              callerAddress: TestHandler.address2,
                                              callValue: U256.ZERO)
                // TestHandler.address1 occupies only the low 160 bits of the stack word.
                let origin = U256(l0: 0xc11a_1702_db4e_5001, l1: 0xa6d9_67db_d760_9346, h0: 0x9a64_02ee, h1: 0)
                let budgets: [(UInt64, UInt64)] = [(2, 0), (10, 8)]
                for fork in HardFork.allCases {
                    for (budget, remaining) in budgets {
                        let m = TestMachine.machine(opcode: .ORIGIN, gasLimit: budget, context: context, hardFork: fork)
                        let detail = "fork \(fork), gas \(budget)"

                        m.evalLoop()

                        expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))), description: detail)
                        expect(m.stack.data).to(equal([origin]), description: detail)
                        expect(m.gas.remaining).to(equal(remaining), description: detail)
                    }
                }
            }
        }
    }
}
