
@testable import Interpreter
import Nimble
import PrimitiveTypes
import Quick

final class MLoadSpec: QuickSpec {
    override class func spec() {
        describe("Instruction MLOAD") {
            it("with OutOfGas result for size=1") {
                let m = TestMachine.machine(opcode: Opcode.MLOAD, gasLimit: 1)

                _ = m.stack.push(value: U256(from: 1))
                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Error(.OutOfGas))))
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(1))
                expect(m.gas.memoryGas.numWords).to(equal(0))
                expect(m.gas.memoryGas.gasCost).to(equal(0))
            }

            it("check stack underflow errors is as expected") {
                let m = TestMachine.machine(opcode: Opcode.MLOAD, gasLimit: 10)
                m.evalLoop()
                expect(m.machineStatus).to(equal(.Exit(.Error(.StackUnderflow))))
                expect(m.gas.remaining).to(equal(10))
                expect(m.gas.memoryGas.numWords).to(equal(0))
                expect(m.gas.memoryGas.gasCost).to(equal(0))
            }

            it("gas overflow for resized memoryGasCost") {
                let m = TestMachine.machine(opcode: Opcode.MLOAD, gasLimit: 10)
                _ = m.stack.push(value: U256(from: 97))
                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Error(.OutOfGas))))
                expect(m.stack.length).to(equal(1))
                expect(m.gas.remaining).to(equal(7))
                expect(m.gas.memoryGas.numWords).to(equal(5))
                expect(m.gas.memoryGas.gasCost).to(equal(15))
            }

            it("rejects an offset outside Int before charging gas") {
                let m = TestMachine.machine(opcode: Opcode.MLOAD, gasLimit: 100)
                let offset = U256(from: [1, 1, 0, 0])
                m.stackPush(value: offset)
                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Error(.OutOfGas))))
                expect(m.stack.data).to(equal([offset]))
                expect(m.memory.effectiveLength).to(equal(0))
                expect(m.gas.remaining).to(equal(100))
                expect(m.gas.memoryGas.numWords).to(equal(0))
                expect(m.gas.memoryGas.gasCost).to(equal(0))
            }

            it("charges only the third word when loading past an unaligned MSTORE") {
                let m = TestMachine.machine(opcodes: [.MSTORE, .MLOAD], gasLimit: 100)
                let bytes = [UInt8](repeating: 3, count: 14) + [UInt8](repeating: 0, count: 18)
                m.stackPush(value: U256.fromBigEndian(from: bytes))
                m.stackPush(value: U256(from: 31))
                m.step()
                expect(m.gas.remaining).to(equal(91))
                expect(m.gas.memoryGas.numWords).to(equal(2))

                m.stackPush(value: U256(from: 33))
                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))
                let expected = [UInt8](repeating: 3, count: 12) + [UInt8](repeating: 0, count: 20)
                expect(m.stack.data.map(\.toBigEndian)).to(equal([expected]))
                expect(m.gas.remaining).to(equal(85))
                expect(m.gas.memoryGas.numWords).to(equal(3))
                expect(m.gas.memoryGas.gasCost).to(equal(9))
            }
        }
    }
}
