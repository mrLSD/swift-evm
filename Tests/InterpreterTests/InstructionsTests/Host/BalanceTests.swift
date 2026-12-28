@testable import Interpreter
import Nimble
import PrimitiveTypes
import Quick

class InstructionBalanceSpec: QuickSpec {
    override class func spec() {
        describe("Instruction BALANCE") {
            let forks = HardFork.allCases
            let tangerine = forks.drop(while: { $0 != .Tangerine })
            let istanbul = tangerine.drop(while: { $0 != .Istanbul })
            let berlin = istanbul.drop(while: { $0 != .Berlin })
            let eras: [(forks: ArraySlice<HardFork>, first: UInt64, repeated: UInt64, tracksAccess: Bool)] = [
                (forks.prefix(while: { $0 != .Tangerine }), 20, 20, false),
                (tangerine.prefix(while: { $0 != .Istanbul }), 400, 400, false),
                (istanbul.prefix(while: { $0 != .Berlin }), 700, 700, false),
                (berlin, 2600, 100, true)
            ]

            it("with OutOfGas result") {
                let m = TestMachine.machine(opcode: Opcode.BALANCE, gasLimit: 1)
                let val1 = U256.fromBigEndian(from: H256(from: TestHandler.address1).BYTES)
                _ = m.stack.push(value: val1)

                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Error(.OutOfGas))))
                expect(m.stack.length).to(equal(0))
                expect(m.gas.remaining).to(equal(1))
                expect((m.handler as! TestHandler).accessedAddresses).to(equal([TestHandler.address1]))
            }

            it("check stack") {
                let m = TestMachine.machine(opcode: Opcode.BALANCE, gasLimit: 3000)
                m.evalLoop()
                expect(m.machineStatus).to(equal(.Exit(.Error(.StackUnderflow))))

                let m1 = TestMachine.machine(opcode: Opcode.BALANCE, gasLimit: 3000)
                let val1 = U256.fromBigEndian(from: H256(from: TestHandler.address1).BYTES)
                _ = m1.stack.push(value: val1)

                m1.evalLoop()
                expect(m1.machineStatus).to(equal(.Exit(.Success(.Stop))))
            }

            it("get not existed address") {
                let m = TestMachine.machine(opcode: Opcode.BALANCE, gasLimit: 3000)
                _ = m.stack.push(value: U256(from: 1))

                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))

                let result = m.stack.pop()
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256.ZERO))
                })

                expect(m.stack.length).to(equal(0))
                expect(m.gas.remaining).to(equal(400))
            }

            it("cold and warm address") {
                let m = TestMachine.machine(opcodes: [Opcode.BALANCE, Opcode.POP, Opcode.BALANCE], gasLimit: 3000)
                let val1 = U256.fromBigEndian(from: H256(from: TestHandler.address1).BYTES)
                _ = m.stack.push(value: val1)
                _ = m.stack.push(value: val1)

                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))

                let result = m.stack.pop()
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256(from: 5)))
                })

                expect(m.stack.length).to(equal(0))
                // Gas cost = 2600 (cold) + 100 (warm) + 2 (POP opcode)
                expect(m.gas.remaining).to(equal(298))
            }

            it("prices the executing account, its caller, the coinbase and a precompile by the journal alone") {
                let caller = TestHandler.address3
                let precompile = H160(from: [UInt8](repeating: 0, count: 19) + [1])
                let context = Machine.Context(targetAddress: TestHandler.address1, callerAddress: caller, callValue: .ZERO)
                // TestHandler reports address1 as the origin and address2 as the coinbase; they hold 5 and 10.
                let roles: [(name: String, address: H160, balance: UInt64)] = [
                    ("executing account", TestHandler.address1, 5), ("caller", caller, 0), ("coinbase", TestHandler.address2, 10), ("precompile", precompile, 0)
                ]
                for fork in berlin {
                    for role in roles {
                        for warm in [false, true] {
                            let m = TestMachine.machine(opcode: .BALANCE, gasLimit: warm ? 100 : 2600, context: context, hardFork: fork)
                            let handler = m.handler as! TestHandler
                            if warm {
                                handler.accessedAddresses.insert(role.address)
                            }
                            let detail = "fork \(fork), \(role.name), warm \(warm)"
                            expect(m.stack.push(value: U256(from: H256(from: role.address)))).to(beSuccess())

                            m.evalLoop()

                            expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))), description: detail)
                            expect(m.stack.data).to(equal([U256(from: role.balance)]), description: detail)
                            expect(m.gas.remaining).to(equal(0), description: detail)
                            expect(handler.isColdRequests).to(equal([role.address]), description: detail)
                            expect(handler.warmTargetRequests).to(equal(warm ? [] : [role.address]), description: detail)
                        }
                    }
                }
            }

            it("uses only the low 160 bits for pricing and balance reads at the exact gas boundary") {
                expect(eras.compactMap { $0.forks.first }).to(equal([.Frontier, .Tangerine, .Istanbul, .Berlin]))
                expect(eras.dropLast().compactMap { $0.forks.last }).to(equal([.Homestead, .Constantinople, .Istanbul]))

                // Masking must select the second account (10), even though the origin holds 5.
                let address = TestHandler.address2
                let word = U256(l0: 0xc11a_1702_db4e_5002, l1: 0xa6d9_67db_d760_9346,
                                h0: 0xfeed_beef_9a64_02ee, h1: .max)
                for (forks, firstCost, repeatCost, tracksAccess) in eras {
                    for fork in forks {
                        for warm in tracksAccess ? [false, true] : [false] {
                            let cost = warm ? repeatCost : firstCost
                            for budget in [cost - 1, cost] {
                                let m = TestMachine.machine(opcodes: [.BALANCE], gasLimit: budget, memoryLimit: 0, hardFork: fork)
                                let handler = m.handler as! TestHandler
                                if warm {
                                    handler.accessedAddresses.insert(address)
                                }
                                let detail = "fork \(fork), warm \(warm), gas \(budget)"
                                m.stackPush(value: word)

                                m.evalLoop()

                                expect(handler.isColdRequests).to(equal(tracksAccess ? [address] : []), description: detail)
                                expect(handler.warmTargetRequests).to(equal(tracksAccess && !warm ? [address] : []), description: detail)
                                if budget == cost {
                                    expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))), description: detail)
                                    expect(handler.balanceRequests).to(equal([address]), description: detail)
                                    expect(m.stack.data).to(equal([U256(from: 10)]), description: detail)
                                    expect(m.gas.remaining).to(equal(0), description: detail)
                                } else {
                                    expect(m.machineStatus).to(equal(.Exit(.Error(.OutOfGas))), description: detail)
                                    expect(handler.balanceRequests).to(beEmpty(), description: detail)
                                    expect(m.stack.data).to(beEmpty(), description: detail)
                                    expect(m.gas.remaining).to(equal(budget), description: detail)
                                }
                            }
                        }
                    }
                }
            }

            it("Istanbul hard fork") {
                let m = TestMachine.machine(opcodes: [Opcode.BALANCE], gasLimit: 3000, memoryLimit: 1024, hardFork: .Istanbul)
                let val1 = U256.fromBigEndian(from: H256(from: TestHandler.address1).BYTES)
                _ = m.stack.push(value: val1)

                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))

                let result = m.stack.pop()
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256(from: 5)))
                })

                expect(m.stack.length).to(equal(0))
                expect(m.gas.remaining).to(equal(2300))
            }

            it("Tangerine hard fork") {
                let m = TestMachine.machine(opcodes: [Opcode.BALANCE], gasLimit: 3000, memoryLimit: 1024, hardFork: .Tangerine)
                let val1 = U256.fromBigEndian(from: H256(from: TestHandler.address1).BYTES)
                _ = m.stack.push(value: val1)

                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))

                let result = m.stack.pop()
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256(from: 5)))
                })

                expect(m.stack.length).to(equal(0))
                expect(m.gas.remaining).to(equal(2600))
            }

            it("Homestead hard fork") {
                let m = TestMachine.machine(opcodes: [Opcode.BALANCE], gasLimit: 3000, memoryLimit: 1024, hardFork: .Homestead)
                let val1 = U256.fromBigEndian(from: H256(from: TestHandler.address1).BYTES)
                _ = m.stack.push(value: val1)

                m.evalLoop()

                expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))))

                let result = m.stack.pop()
                expect(result).to(beSuccess { value in
                    expect(value).to(equal(U256(from: 5)))
                })

                expect(m.stack.length).to(equal(0))
                expect(m.gas.remaining).to(equal(2980))
            }

            it("charges the active tariff on the first and repeated account access") {
                let address = U256(from: H256(from: TestHandler.address1))
                for (era, firstCost, repeatCost, tracksAccess) in eras {
                    for fork in era {
                        let m = TestMachine.machine(opcodes: [.BALANCE, .POP, .BALANCE], gasLimit: 3000, memoryLimit: 0, hardFork: fork)
                        let handler = m.handler as! TestHandler
                        m.stackPush(value: address)
                        m.stackPush(value: address)

                        m.step()

                        expect(m.gas.spent).to(equal(firstCost), description: "fork \(fork)")
                        expect(m.stack.data).to(equal([address, U256(from: 5)]), description: "fork \(fork)")
                        expect(handler.accessedAddresses).to(equal(tracksAccess ? [TestHandler.address1] : []), description: "fork \(fork)")

                        m.evalLoop()

                        expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))), description: "fork \(fork)")
                        expect(m.gas.spent).to(equal(firstCost + 2 + repeatCost), description: "fork \(fork)")
                        expect(m.stack.data).to(equal([U256(from: 5)]), description: "fork \(fork)")
                        expect(handler.isColdRequests).to(equal(tracksAccess ? [TestHandler.address1, TestHandler.address1] : []), description: "fork \(fork)")
                        expect(handler.warmTargetRequests).to(equal(tracksAccess ? [TestHandler.address1] : []), description: "fork \(fork)")
                    }
                }
            }
        }
    }
}
