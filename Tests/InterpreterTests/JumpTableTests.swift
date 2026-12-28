@testable import Interpreter
import Nimble
import PrimitiveTypes
import Quick

final class JumpTableSpec: QuickSpec {
    override class func spec() {
        describe("Machine JumpTable") {
            it("check opcodes index and out of code size") {
                let m = TestMachine.machine(opcodes: [Opcode.ADD, Opcode.PC, Opcode.SUB], gasLimit: 10)
                for i in 0 ..< m.codeSize + 5 {
                    let isValue = m.isValidJumpDestination(at: i)
                    expect(isValue).to(equal(false))
                }
            }

            it("skips every data byte of full and truncated PUSH1 through PUSH32") {
                for width in 1 ... 32 {
                    let push = Opcode.PUSH1.rawValue + UInt8(width - 1)
                    for available in 0 ... width {
                        var code = [Opcode.ADD.rawValue, Opcode.JUMPDEST.rawValue, push]
                        code += [UInt8](repeating: Opcode.JUMPDEST.rawValue, count: available)
                        if available == width {
                            code += [Opcode.JUMPDEST.rawValue, Opcode.ADD.rawValue]
                        }
                        let expected = available == width ? [1, 3 + width] : [1]

                        for fork in HardFork.allCases {
                            let m = TestMachine.machine(rawCode: code, gasLimit: 0, hardFork: fork)
                            let destinations = code.indices.filter { m.isValidJumpDestination(at: $0) }
                            expect(destinations).to(equal(expected), description: "fork=\(fork), PUSH\(width), available=\(available)")
                        }
                    }
                }
            }
        }
    }
}
