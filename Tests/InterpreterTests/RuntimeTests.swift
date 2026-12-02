
@testable import Interpreter
import Nimble
import PrimitiveTypes
import Quick

final class RuntimeSpec: QuickSpec {
    override class func spec() {
        describe("Runtime") {
            it("prepares an unstarted machine with the supplied inputs and memory limit") {
                let context = Machine.Context(targetAddress: H160.MAX, callerAddress: H160(l0: 0, l1: 0, l2: 1), callValue: U256(from: 7))
                let state = ExecutionState()
                let handler = TestHandler()
                let runtime = Runtime(
                    code: [0xFE], data: [0xAB, 0xCD], gasLimit: 41, memoryLimit: 64,
                    context: context, state: state, handler: handler, hardFork: .Frontier
                )
                let machine = runtime.machine
                expect(machine.code).to(equal([0xFE]))
                expect(machine.data).to(equal([0xAB, 0xCD]))
                expect(machine.gas.remaining).to(equal(41))
                expect(machine.context.targetAddress).to(equal(context.targetAddress))
                expect(machine.context.callerAddress).to(equal(context.callerAddress))
                expect(machine.context.callValue).to(equal(context.callValue))
                expect(machine.state === state).to(beTrue())
                expect(machine.handler as AnyObject === handler).to(beTrue())
                expect(machine.machineStatus).to(equal(.NotStarted))
                expect(machine.pc).to(equal(0))
                expect(machine.stack.length).to(equal(0))
                expect(machine.memory.effectiveLength).to(equal(0))
                expect(machine.memory.limit).to(equal(64))
                expect(machine.memory.resize(end: 64)).to(beTrue())
                expect(machine.memory.resize(end: 65)).to(beFalse())
            }

            it("passes the selected hard fork to the machine") {
                for fork in HardFork.allCases {
                    let runtime = Runtime(
                        code: [], data: [], gasLimit: 0, memoryLimit: 0, context: TestMachine.defaultContext(),
                        state: ExecutionState(), handler: TestHandler(), hardFork: fork
                    )
                    expect(runtime.machine.hardFork).to(equal(fork), description: "fork \(fork)")
                }
            }
        }
    }
}
