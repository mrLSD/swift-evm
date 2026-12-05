@testable import Interpreter
import Nimble
import PrimitiveTypes
import Quick

final class ExecutionStateSpec: QuickSpec {
    override class func spec() {
        describe("ExecutionState") {
            context("warm and cold storage slots") {
                it("tracks the full address and key of each accessed slot") {
                    let state = ExecutionState()
                    let address = TestHandler.address1
                    expect(state.isCold(address: address, index: .ZERO)).to(beTrue())

                    state.warm(address: address, index: .ZERO, isCold: false)
                    expect(state.isCold(address: address, index: .ZERO)).to(beTrue())

                    state.warm(address: address, index: .ZERO)
                    state.warm(address: address, index: .ZERO)
                    expect(state.accessedStorage.count).to(equal(1))
                    expect(state.isCold(address: address, index: .ZERO)).to(beFalse())
                    expect(state.isCold(address: address, index: .MAX)).to(beTrue())
                    expect(state.isCold(address: TestHandler.address2, index: .ZERO)).to(beTrue())

                    state.warm(address: TestHandler.address2, index: .MAX)
                    expect(state.isCold(address: TestHandler.address2, index: .MAX)).to(beFalse())
                }

                it("inherits warm slots without changing parents or siblings") {
                    let parent = ExecutionState()
                    let child = ExecutionState()
                    let grandchild = ExecutionState()
                    let sibling = ExecutionState()
                    child.parent = parent
                    grandchild.parent = child
                    sibling.parent = parent
                    let address = TestHandler.address1
                    parent.warm(address: address, index: .ZERO)
                    expect(grandchild.isCold(address: address, index: .ZERO)).to(beFalse())
                    expect(grandchild.isCold(address: address, index: .MAX)).to(beTrue())

                    child.warm(address: address, index: .MAX)
                    expect(grandchild.isCold(address: address, index: .MAX)).to(beFalse())
                    expect(parent.isCold(address: address, index: .MAX)).to(beTrue())
                    expect(sibling.isCold(address: address, index: .MAX)).to(beTrue())
                    expect(grandchild.accessedStorage).to(beEmpty())
                }
            }
        }
    }
}
